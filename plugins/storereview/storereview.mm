#include "storereview.h"

#import <StoreKit/StoreKit.h>
#import <UIKit/UIKit.h>

void StoreReview::_bind_methods() {
	ClassDB::bind_method(D_METHOD("ask"), &StoreReview::ask);
	ADD_SIGNAL(MethodInfo("review_done", PropertyInfo(Variant::STRING, "result")));
}

void StoreReview::ask() {
	// Called from the game's main thread, which is the app's main thread on iOS.
	if (@available(iOS 14.0, *)) {
	} else {
		emit_signal("review_done", "old_ios");
		return;
	}
	UIWindowScene *active = nil;
	for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
		if ([scene isKindOfClass:[UIWindowScene class]] && scene.activationState == UISceneActivationStateForegroundActive) {
			active = (UIWindowScene *)scene;
			break;
		}
	}
	if (active == nil) {
		emit_signal("review_done", "no_scene");
		return;
	}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
	if (@available(iOS 14.0, *)) {
		[SKStoreReviewController requestReviewInScene:active];
	}
#pragma clang diagnostic pop
	emit_signal("review_done", "done");
}
