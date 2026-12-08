#ifndef MP4CLIP_H
#define MP4CLIP_H

#include "core/object/class_db.h"

// A flight clip as an MP4 (H.264 video, AAC sound), the iOS twin of the
// Android plugin (native/android/mp4clip in the game): the same singleton
// name and calls, so scripts/paper/PaperController.gd make_clip() uses
// either. begin(), then addFrame() for each frame (width x height x 3 bytes
// of RGB, rows top to bottom), audio() once with the whole sound (16-bit
// little-endian mono PCM), finish() (may run on a worker thread).
//
// The video is written to a temporary file as the frames come. finish()
// writes the sound alone to a second temporary file and puts the two
// together into the clip without encoding the video again.
class Mp4Clip : public Object {
	GDCLASS(Mp4Clip, Object);

	void *state = nullptr; // Mp4ClipState, an Objective-C object kept alive by CFBridgingRetain.

	void release();

protected:
	static void _bind_methods();

public:
	bool begin(const String &p_path, int p_width, int p_height, int p_fps, int p_bitrate);
	bool add_frame(const PackedByteArray &p_rgb);
	bool audio(const PackedByteArray &p_pcm, int p_sample_rate);
	bool finish();

	~Mp4Clip();
};

#endif
