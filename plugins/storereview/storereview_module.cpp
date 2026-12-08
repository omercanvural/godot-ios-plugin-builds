#include "storereview_module.h"

#include "core/config/engine.h"

#include "storereview.h"

static StoreReview *store_review = nullptr;

void register_storereview_types() {
	store_review = memnew(StoreReview);
	Engine::get_singleton()->add_singleton(Engine::Singleton("StoreReview", store_review));
}

void unregister_storereview_types() {
	if (store_review) {
		memdelete(store_review);
		store_review = nullptr;
	}
}
