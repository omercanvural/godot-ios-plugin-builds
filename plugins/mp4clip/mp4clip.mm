#include "mp4clip.h"

#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#include <unistd.h>

@interface Mp4ClipState : NSObject
@property(nonatomic, strong) NSString *path;
@property(nonatomic, strong) NSString *videoPath;
@property(nonatomic, strong) AVAssetWriter *writer;
@property(nonatomic, strong) AVAssetWriterInput *input;
@property(nonatomic, strong) AVAssetWriterInputPixelBufferAdaptor *adaptor;
@property(nonatomic, strong) NSData *pcm;
@property(nonatomic) int sampleRate;
@property(nonatomic) int width;
@property(nonatomic) int height;
@property(nonatomic) int fps;
@property(nonatomic) int64_t frames;
@end

@implementation Mp4ClipState
@end

static NSString *temp_path(NSString *ext) {
	NSString *name = [NSString stringWithFormat:@"clip_%@.%@", [[NSUUID UUID] UUIDString], ext];
	return [NSTemporaryDirectory() stringByAppendingPathComponent:name];
}

// Waits for an input to take more data. Offline writing is quick; a stuck
// writer gives up after about two seconds rather than freezing the game.
static bool wait_ready(AVAssetWriter *writer, AVAssetWriterInput *input) {
	for (int i = 0; i < 2000; i++) {
		if (writer.status != AVAssetWriterStatusWriting) {
			return false;
		}
		if (input.readyForMoreMediaData) {
			return true;
		}
		usleep(1000);
	}
	return false;
}

static bool finish_writer(AVAssetWriter *writer) {
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	[writer finishWritingWithCompletionHandler:^{
		dispatch_semaphore_signal(done);
	}];
	dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC));
	return writer.status == AVAssetWriterStatusCompleted;
}

// The whole sound as AAC in an .m4a. Returns the file's path or nil.
static NSString *write_sound(NSData *pcm, int rate) {
	NSString *path = temp_path(@"m4a");
	NSError *error = nil;
	AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:path] fileType:AVFileTypeAppleM4A error:&error];
	if (writer == nil) {
		return nil;
	}
	NSDictionary *settings = @{
		AVFormatIDKey : @(kAudioFormatMPEG4AAC),
		AVNumberOfChannelsKey : @1,
		AVSampleRateKey : @(rate),
		AVEncoderBitRateKey : @64000,
	};
	AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:settings];
	input.expectsMediaDataInRealTime = NO;
	if (![writer canAddInput:input]) {
		return nil;
	}
	[writer addInput:input];

	AudioStreamBasicDescription asbd = {};
	asbd.mSampleRate = rate;
	asbd.mFormatID = kAudioFormatLinearPCM;
	asbd.mFormatFlags = kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked;
	asbd.mBytesPerPacket = 2;
	asbd.mFramesPerPacket = 1;
	asbd.mBytesPerFrame = 2;
	asbd.mChannelsPerFrame = 1;
	asbd.mBitsPerChannel = 16;
	CMAudioFormatDescriptionRef format = NULL;
	if (CMAudioFormatDescriptionCreate(kCFAllocatorDefault, &asbd, 0, NULL, 0, NULL, NULL, &format) != noErr) {
		return nil;
	}
	if (![writer startWriting]) {
		CFRelease(format);
		return nil;
	}
	[writer startSessionAtSourceTime:kCMTimeZero];

	const int64_t total = (int64_t)pcm.length / 2;
	const int64_t chunk = 8192;
	bool ok = true;
	for (int64_t at = 0; at < total && ok; at += chunk) {
		const int64_t count = MIN(chunk, total - at);
		CMBlockBufferRef block = NULL;
		OSStatus status = CMBlockBufferCreateWithMemoryBlock(kCFAllocatorDefault, NULL, (size_t)(count * 2), kCFAllocatorDefault, NULL, 0, (size_t)(count * 2), kCMBlockBufferAssureMemoryNowFlag, &block);
		if (status == noErr) {
			status = CMBlockBufferReplaceDataBytes((const uint8_t *)pcm.bytes + at * 2, block, 0, (size_t)(count * 2));
		}
		CMSampleBufferRef sample = NULL;
		if (status == noErr) {
			status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(kCFAllocatorDefault, block, format, (CMItemCount)count, CMTimeMake(at, rate), NULL, &sample);
		}
		if (block) {
			CFRelease(block);
		}
		ok = status == noErr && sample != NULL && wait_ready(writer, input) && [input appendSampleBuffer:sample];
		if (sample) {
			CFRelease(sample);
		}
	}
	CFRelease(format);
	[input markAsFinished];
	if (!finish_writer(writer) || !ok) {
		[[NSFileManager defaultManager] removeItemAtPath:path error:nil];
		return nil;
	}
	return path;
}

// The video file and the sound file together, video copied as it is.
static bool join(NSString *video_path, NSString *sound_path, NSString *out_path) {
	AVURLAsset *video = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:video_path] options:nil];
	AVURLAsset *sound = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:sound_path] options:nil];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
	AVAssetTrack *video_track = [[video tracksWithMediaType:AVMediaTypeVideo] firstObject];
	AVAssetTrack *sound_track = [[sound tracksWithMediaType:AVMediaTypeAudio] firstObject];
#pragma clang diagnostic pop
	if (video_track == nil || sound_track == nil) {
		return false;
	}
	AVMutableComposition *mix = [AVMutableComposition composition];
	CMTimeRange range = CMTimeRangeMake(kCMTimeZero, video.duration);
	AVMutableCompositionTrack *v = [mix addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
	if (![v insertTimeRange:range ofTrack:video_track atTime:kCMTimeZero error:nil]) {
		return false;
	}
	AVMutableCompositionTrack *a = [mix addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
	CMTime sound_length = CMTimeMinimum(sound.duration, video.duration);
	[a insertTimeRange:CMTimeRangeMake(kCMTimeZero, sound_length) ofTrack:sound_track atTime:kCMTimeZero error:nil];

	AVAssetExportSession *export_session = [AVAssetExportSession exportSessionWithAsset:mix presetName:AVAssetExportPresetPassthrough];
	if (export_session == nil) {
		return false;
	}
	[[NSFileManager defaultManager] removeItemAtPath:out_path error:nil];
	export_session.outputURL = [NSURL fileURLWithPath:out_path];
	export_session.outputFileType = AVFileTypeMPEG4;
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
	[export_session exportAsynchronouslyWithCompletionHandler:^{
		dispatch_semaphore_signal(done);
	}];
	dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC));
	return export_session.status == AVAssetExportSessionStatusCompleted;
#pragma clang diagnostic pop
}

void Mp4Clip::_bind_methods() {
	ClassDB::bind_method(D_METHOD("begin", "path", "width", "height", "fps", "bitrate"), &Mp4Clip::begin);
	ClassDB::bind_method(D_METHOD("addFrame", "rgb"), &Mp4Clip::add_frame);
	ClassDB::bind_method(D_METHOD("audio", "pcm", "sample_rate"), &Mp4Clip::audio);
	ClassDB::bind_method(D_METHOD("finish"), &Mp4Clip::finish);
}

void Mp4Clip::release() {
	if (state != nullptr) {
		Mp4ClipState *s = (Mp4ClipState *)CFBridgingRelease(state);
		state = nullptr;
		if (s.writer.status == AVAssetWriterStatusWriting) {
			[s.writer cancelWriting];
		}
		if (s.videoPath) {
			[[NSFileManager defaultManager] removeItemAtPath:s.videoPath error:nil];
		}
	}
}

bool Mp4Clip::begin(const String &p_path, int p_width, int p_height, int p_fps, int p_bitrate) {
	release();
	if (p_width <= 0 || p_height <= 0 || p_width % 2 != 0 || p_height % 2 != 0) {
		return false;
	}
	Mp4ClipState *s = [Mp4ClipState new];
	s.path = [NSString stringWithUTF8String:p_path.utf8().get_data()];
	s.videoPath = temp_path(@"mp4");
	s.width = p_width;
	s.height = p_height;
	s.fps = MAX(1, MIN(60, p_fps));
	s.frames = 0;

	NSError *error = nil;
	s.writer = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:s.videoPath] fileType:AVFileTypeMPEG4 error:&error];
	if (s.writer == nil) {
		return false;
	}
	NSDictionary *settings = @{
		AVVideoCodecKey : AVVideoCodecTypeH264,
		AVVideoWidthKey : @(p_width),
		AVVideoHeightKey : @(p_height),
		AVVideoCompressionPropertiesKey : @{
			AVVideoAverageBitRateKey : @(p_bitrate),
			AVVideoMaxKeyFrameIntervalKey : @(s.fps),
			AVVideoProfileLevelKey : AVVideoProfileLevelH264HighAutoLevel,
		},
	};
	s.input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
	s.input.expectsMediaDataInRealTime = NO;
	if (![s.writer canAddInput:s.input]) {
		return false;
	}
	[s.writer addInput:s.input];
	NSDictionary *buffers = @{
		(id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
		(id)kCVPixelBufferWidthKey : @(p_width),
		(id)kCVPixelBufferHeightKey : @(p_height),
	};
	s.adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:s.input sourcePixelBufferAttributes:buffers];
	if (![s.writer startWriting]) {
		return false;
	}
	[s.writer startSessionAtSourceTime:kCMTimeZero];
	state = (void *)CFBridgingRetain(s);
	return true;
}

bool Mp4Clip::add_frame(const PackedByteArray &p_rgb) {
	if (state == nullptr) {
		return false;
	}
	Mp4ClipState *s = (__bridge Mp4ClipState *)state;
	const int w = s.width;
	const int h = s.height;
	if (p_rgb.size() < (int64_t)w * h * 3 || !wait_ready(s.writer, s.input)) {
		return false;
	}
	CVPixelBufferPoolRef pool = s.adaptor.pixelBufferPool;
	if (pool == NULL) {
		return false;
	}
	CVPixelBufferRef buffer = NULL;
	if (CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) != kCVReturnSuccess || buffer == NULL) {
		return false;
	}
	CVPixelBufferLockBaseAddress(buffer, 0);
	uint8_t *base = (uint8_t *)CVPixelBufferGetBaseAddress(buffer);
	const size_t stride = CVPixelBufferGetBytesPerRow(buffer);
	const uint8_t *rgb = p_rgb.ptr();
	for (int y = 0; y < h; y++) {
		const uint8_t *from = rgb + (size_t)y * w * 3;
		uint8_t *to = base + (size_t)y * stride;
		for (int x = 0; x < w; x++) {
			to[0] = from[2];
			to[1] = from[1];
			to[2] = from[0];
			to[3] = 255;
			from += 3;
			to += 4;
		}
	}
	CVPixelBufferUnlockBaseAddress(buffer, 0);
	const bool ok = [s.adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeMake(s.frames, s.fps)];
	CVPixelBufferRelease(buffer);
	if (ok) {
		s.frames += 1;
	}
	return ok;
}

bool Mp4Clip::audio(const PackedByteArray &p_pcm, int p_sample_rate) {
	if (state == nullptr || p_sample_rate <= 0 || p_pcm.size() < 2) {
		return false;
	}
	Mp4ClipState *s = (__bridge Mp4ClipState *)state;
	s.pcm = [NSData dataWithBytes:p_pcm.ptr() length:(NSUInteger)p_pcm.size()];
	s.sampleRate = p_sample_rate;
	return true;
}

bool Mp4Clip::finish() {
	if (state == nullptr) {
		return false;
	}
	Mp4ClipState *s = (Mp4ClipState *)CFBridgingRelease(state);
	state = nullptr;
	bool ok = false;
	@autoreleasepool {
		if (s.frames > 0) {
			[s.input markAsFinished];
			[s.writer endSessionAtSourceTime:CMTimeMake(s.frames, s.fps)];
			ok = finish_writer(s.writer);
		} else {
			[s.writer cancelWriting];
		}
		NSFileManager *files = [NSFileManager defaultManager];
		if (ok) {
			[files removeItemAtPath:s.path error:nil];
			// A clip without its sound is still worth keeping.
			NSString *sound = s.pcm ? write_sound(s.pcm, s.sampleRate) : nil;
			bool joined = sound != nil && join(s.videoPath, sound, s.path);
			if (sound) {
				[files removeItemAtPath:sound error:nil];
			}
			if (!joined) {
				[files removeItemAtPath:s.path error:nil];
				ok = [files moveItemAtPath:s.videoPath toPath:s.path error:nil];
			}
		}
		[files removeItemAtPath:s.videoPath error:nil];
		NSLog(@"Mp4Clip: %lld frames %dx%d, ok=%d", s.frames, s.width, s.height, ok ? 1 : 0);
	}
	return ok;
}

Mp4Clip::~Mp4Clip() {
	release();
}
