#include "mp4clip_module.h"

#include "core/config/engine.h"

#include "mp4clip.h"

static Mp4Clip *mp4_clip = nullptr;

void register_mp4clip_types() {
	mp4_clip = memnew(Mp4Clip);
	Engine::get_singleton()->add_singleton(Engine::Singleton("Mp4Clip", mp4_clip));
}

void unregister_mp4clip_types() {
	if (mp4_clip) {
		memdelete(mp4_clip);
		mp4_clip = nullptr;
	}
}
