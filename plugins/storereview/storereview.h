#ifndef STOREREVIEW_H
#define STOREREVIEW_H

#include "core/object/class_db.h"

// The App Store's own rating card (SKStoreReviewController), asked for once
// by the game (scripts/meta/StoreReview.gd) at a calm moment. Same face as
// the Android plugin: ask(), and a review_done(result) signal. iOS decides
// whether the card really shows (at most three times a year) and never says;
// "done" means it was asked, "no_scene" that no active window was found.
class StoreReview : public Object {
	GDCLASS(StoreReview, Object);

protected:
	static void _bind_methods();

public:
	void ask();
};

#endif
