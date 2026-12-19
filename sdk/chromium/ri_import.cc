#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "base/compiler_specific.h"
#include "base/containers/flat_set.h"
#include "base/containers/span.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/scoped_refptr.h"
#include "base/memory/weak_ptr.h"
#include "base/one_shot_event.h"
#include "base/scoped_observation.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/cancelable_task_tracker.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "chrome/browser/autofill/personal_data_manager_factory.h"
#include "chrome/browser/extensions/updater/extension_updater.h"
#include "chrome/browser/favicon/favicon_service_factory.h"
#include "chrome/browser/history/history_service_factory.h"
#include "chrome/browser/password_manager/factories/profile_password_store_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/search_engines/template_url_service_factory.h"
#include "chrome/browser/ui/toolbar/toolbar_actions_model.h"
#include "components/autofill/core/browser/country_type.h"
#include "components/autofill/core/browser/data_manager/addresses/address_data_manager.h"
#include "components/autofill/core/browser/data_manager/payments/payments_data_manager.h"
#include "components/autofill/core/browser/data_manager/personal_data_manager.h"
#include "components/autofill/core/browser/data_model/addresses/autofill_i18n_api.h"
#include "components/autofill/core/browser/data_model/addresses/autofill_profile.h"
#include "components/autofill/core/browser/data_model/payments/credit_card.h"
#include "components/autofill/core/browser/field_types.h"
#include "components/crx_file/id_util.h"
#include "components/favicon/core/favicon_service.h"
#include "components/favicon_base/favicon_types.h"
#include "components/history/core/browser/history_backend.h"
#include "components/history/core/browser/history_database.h"
#include "components/history/core/browser/history_db_task.h"
#include "components/history/core/browser/history_service.h"
#include "components/history/core/browser/history_types.h"
#include "components/keyed_service/core/service_access_type.h"
#include "components/password_manager/core/browser/password_form.h"
#include "components/password_manager/core/browser/password_store/password_store_consumer.h"
#include "components/password_manager/core/browser/password_store/password_store_interface.h"
#include "components/password_manager/core/browser/password_store/stored_credential.h"
#include "components/password_manager/core/browser/password_string.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_data.h"
#include "components/search_engines/template_url_service.h"
#include "content/public/browser/storage_partition.h"
#include "extensions/browser/extension_prefs.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/browser/extension_system.h"
#include "extensions/browser/pending_extension_manager.h"
#include "extensions/browser/updater/extension_downloader_types.h"
#include "extensions/common/extension.h"
#include "extensions/common/extension_urls.h"
#include "net/cookies/canonical_cookie.h"
#include "net/cookies/cookie_access_result.h"
#include "net/cookies/cookie_constants.h"
#include "net/cookies/cookie_inclusion_status.h"
#include "net/cookies/cookie_options.h"
#include "net/cookies/cookie_partition_key.h"
#include "riarc/sdk/chromium/ri_platform.h"
#include "services/network/public/mojom/cookie_manager.mojom.h"
#include "skia/ext/image_operations.h"
#include "third_party/skia/include/core/SkBitmap.h"
#include "ui/base/page_transition_types.h"
#include "ui/gfx/codec/png_codec.h"
#include "ui/gfx/image/image.h"
#include "ui/gfx/image/image_skia.h"
#include "ui/gfx/image/image_skia_rep.h"
#include "url/gurl.h"
#include "url/url_constants.h"
#include <algorithm>
#include <cctype>
#include <cstddef>
#include <cstdint>
#include <list>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <tuple>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace riarc::sdk {
namespace {

constexpr int kMaxFaviconDecodeDimension = 256;

bool OptionalUTF8(const char *raw, std::string *out) {
	if (!raw) {
		out->clear();
		return true;
	}
	if (!base::IsStringUTF8(raw))
		return false;
	*out = raw;
	return true;
}

base::Time TimeFromUnixMicros(int64_t micros) {
	if (micros <= 0)
		return base::Time();
	return base::Time::UnixEpoch() + base::Microseconds(micros);
}

bool AllowImportedExtension(const extensions::Extension *extension, content::BrowserContext *) {
	return extension != nullptr && !extension->is_theme();
}

bool IsAllowedImportedExtensionUpdateUrl(const GURL &update_url) {
	if (!update_url.is_valid() || !update_url.SchemeIs(url::kHttpsScheme))
		return false;
	if (update_url.has_username() || update_url.has_password() || update_url.has_ref())
		return false;
	const GURL store_url = extension_urls::GetDefaultWebstoreUpdateUrl();
	return update_url.host() == store_url.host() && update_url.path() == store_url.path() &&
		   update_url.EffectiveIntPort() == store_url.EffectiveIntPort();
}

net::CookieSameSite ToNetSameSite(ri_cookie_same_site value) {
	switch (value) {
	case RI_COOKIE_SAME_SITE_NO_RESTRICTION:
		return net::CookieSameSite::NO_RESTRICTION;
	case RI_COOKIE_SAME_SITE_LAX:
		return net::CookieSameSite::LAX_MODE;
	case RI_COOKIE_SAME_SITE_STRICT:
		return net::CookieSameSite::STRICT_MODE;
	case RI_COOKIE_SAME_SITE_UNSPECIFIED:
	default:
		return net::CookieSameSite::UNSPECIFIED;
	}
}

gfx::Image BuildFaviconImageFromBytes(base::span<const uint8_t> bytes) {
	if (bytes.empty())
		return gfx::Image();
	SkBitmap bitmap = gfx::PNGCodec::Decode(bytes);
	if (bitmap.drawsNothing()) {
		std::vector<uint8_t> reencoded =
			platform::DecodeImageBytesToPNG(bytes.data(), bytes.size(), kMaxFaviconDecodeDimension);
		if (reencoded.empty())
			return gfx::Image();
		bitmap = gfx::PNGCodec::Decode(reencoded);
	}
	if (bitmap.drawsNothing() || bitmap.width() <= 0 || bitmap.height() <= 0)
		return gfx::Image();

	auto make_rep = [&](int target_px) -> SkBitmap {
		if (bitmap.width() == target_px && bitmap.height() == target_px)
			return bitmap;
		return skia::ImageOperations::Resize(bitmap, skia::ImageOperations::RESIZE_BEST, target_px,
											 target_px);
	};

	gfx::ImageSkia skia;
	skia.AddRepresentation(gfx::ImageSkiaRep(make_rep(16), 1.0f));
	skia.AddRepresentation(gfx::ImageSkiaRep(make_rep(32), 2.0f));
	return gfx::Image(skia);
}

std::string NormalizeSearchKeyword(std::string_view keyword) {
	return base::ToLowerASCII(base::TrimWhitespaceASCII(keyword, base::TRIM_ALL));
}

bool IsValidSearchURLTemplate(const std::string &raw_url) {
	if (raw_url.empty())
		return false;
	std::string probe = raw_url;
	base::ReplaceSubstringsAfterOffset(&probe, 0, "{searchTerms}", "query");
	GURL parsed(probe);
	return parsed.is_valid() && parsed.SchemeIsHTTPOrHTTPS();
}

std::string ExtractCardDigits(std::string_view raw) {
	std::string digits;
	digits.reserve(raw.size());
	for (char c : raw) {
		if (std::isdigit(static_cast<unsigned char>(c)))
			digits.push_back(c);
	}
	return digits;
}

std::string NormalizeCountryCode(std::string_view raw) {
	std::string trimmed = base::ToUpperASCII(base::TrimWhitespaceASCII(raw, base::TRIM_ALL));
	if (trimmed.size() == 2 && std::isalpha(static_cast<unsigned char>(trimmed[0])) &&
		std::isalpha(static_cast<unsigned char>(trimmed[1]))) {
		return trimmed;
	}
	return autofill::i18n_model_definition::kLegacyHierarchyCountryCodeString;
}

struct OwnedHistoryItem {
	GURL url;
	std::u16string title;
	base::Time visit_time;
	int32_t visit_count = 1;
	int32_t typed_count = 0;
	bool hidden = false;
	bool is_typed_visit = false;
};

struct OwnedExtensionItem {
	std::string extension_id;
	GURL update_url;
	bool pinned = false;
	int32_t pinned_index = -1;
	size_t original_order = 0;
};

struct OwnedSearchEngineItem {
	std::u16string short_name;
	std::u16string keyword;
	std::string normalized_keyword;
	std::string search_url;
	std::string suggest_url;
	GURL favicon_url;
	bool set_as_default = false;
};

struct OwnedAutofillAddress {
	std::u16string full_name;
	std::u16string company_name;
	std::u16string street_address;
	std::u16string city;
	std::u16string state;
	std::u16string postal_code;
	std::string country_code;
	std::u16string phone_number;
	std::u16string email_address;
};

struct OwnedAutofillCard {
	std::u16string name_on_card;
	std::u16string card_number_digits;
	int32_t expiration_month = 0;
	int32_t expiration_year = 0;
	std::u16string nickname;
};

struct CredentialKey {
	std::string signon_realm;
	std::string url;
	std::u16string username_element;
	std::u16string username_value;
	std::u16string password_element;

	bool operator<(const CredentialKey &other) const {
		return std::tie(signon_realm, url, username_element, username_value, password_element) <
			   std::tie(other.signon_realm, other.url, other.username_element, other.username_value,
						other.password_element);
	}
};

CredentialKey MakeCredentialKey(const password_manager::StoredCredential &cred) {
	return CredentialKey{cred.signon_realm, cred.url.spec(), cred.username_element,
						 cred.username_value, cred.password_element};
}

} // namespace

// -----------------------------------------------------------------------------
// ProfileImportTracker
//
// Owns all in-flight asynchronous browser import operations for one profile.
// Destroyed in ShutdownImportsForProfile / ShutdownAllImports before the
// ProfileLease releases its ScopedProfileKeepAlive, cancelling all DB tasks,
// PasswordStoreConsumer requests, TemplateURLService subscriptions, and
// Autofill observers cleanly with zero UAF or hangs.
// -----------------------------------------------------------------------------

class ProfileImportTracker final {
public:
	class Operation {
	public:
		virtual ~Operation() = default;
	};

	ProfileImportTracker(ri_handle profile_handle, Profile *profile)
		: profile_handle_(profile_handle), profile_(profile) {}

	~ProfileImportTracker() {
		auto remaining = DetachAndTakePending();
		DeliverCancelledImports(std::move(remaining));
	}

	ri_handle profile_handle() const { return profile_handle_; }
	Profile *profile() const { return profile_; }
	base::CancelableTaskTracker *task_tracker() { return &task_tracker_; }
	base::WeakPtr<ProfileImportTracker> GetWeakPtr() { return weak_.GetWeakPtr(); }

	uint64_t AllocateOperationId() { return ++next_op_id_; }

	void StoreOperation(uint64_t id, std::unique_ptr<Operation> op) {
		operations_.emplace(id, std::move(op));
	}

	void RemoveOperation(uint64_t id) { operations_.erase(id); }

	uint64_t AllocateSubscriptionId() { return ++next_sub_id_; }

	void StoreTemplateURLSubscription(uint64_t id, base::CallbackListSubscription sub) {
		template_url_subscriptions_.emplace(id, std::move(sub));
	}

	void RemoveTemplateURLSubscription(uint64_t id) { template_url_subscriptions_.erase(id); }

	uint64_t RegisterPending(uint64_t request_id, ri_import_callback callback, void *context) {
		const uint64_t token = ++next_token_;
		pending_requests_.emplace(
			token, PendingImportCancellation{profile_handle_, request_id, callback, context});
		return token;
	}

	void CompletePending(uint64_t token, ri_status status, uint32_t imported, uint32_t skipped,
						 uint32_t failed) {
		auto it = pending_requests_.find(token);
		if (it == pending_requests_.end())
			return;
		PendingImportCancellation req = std::move(it->second);
		pending_requests_.erase(it);
		if (!req.callback)
			return;
		ri_import_result result{};
		result.struct_size = sizeof(result);
		result.profile = req.profile;
		result.request_id = req.request_id;
		result.status = status;
		result.imported_count = imported;
		result.skipped_count = skipped;
		result.failed_count = failed;
		void *ctx = req.context;
		req.context = nullptr;
		req.callback(ctx, &result);
	}

	void PostCompletion(uint64_t token, ri_status status, uint32_t imported, uint32_t skipped,
						uint32_t failed) {
		base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
			FROM_HERE, base::BindOnce(&ProfileImportTracker::CompletePending, weak_.GetWeakPtr(),
									  token, status, imported, skipped, failed));
	}

	std::vector<PendingImportCancellation> DetachAndTakePending() {
		weak_.InvalidateWeakPtrs();
		task_tracker_.TryCancelAll();
		template_url_subscriptions_.clear();
		operations_.clear();
		std::vector<PendingImportCancellation> cancelled;
		cancelled.reserve(pending_requests_.size());
		for (auto &[_, req] : pending_requests_)
			cancelled.push_back(std::move(req));
		pending_requests_.clear();
		return cancelled;
	}

private:
	ri_handle profile_handle_ = 0;
	raw_ptr<Profile> profile_ = nullptr;
	uint64_t next_op_id_ = 0;
	uint64_t next_sub_id_ = 0;
	uint64_t next_token_ = 0;
	base::CancelableTaskTracker task_tracker_;
	std::map<uint64_t, base::CallbackListSubscription> template_url_subscriptions_;
	std::map<uint64_t, std::unique_ptr<Operation>> operations_;
	std::map<uint64_t, PendingImportCancellation> pending_requests_;
	base::WeakPtrFactory<ProfileImportTracker> weak_{this};
};

void ProfileImportTrackerDeleter::operator()(ProfileImportTracker *ptr) const {
	delete ptr;
}

namespace {

ProfileImportTracker *EnsureImportTracker(ri_handle profile_id, ri_status *out_status) {
	if (auto status = Engine::UI(); status != RI_OK) {
		*out_status = status;
		return nullptr;
	}
	auto &e = Engine::Get();
	auto it = e.profiles.find(profile_id);
	if (it == e.profiles.end()) {
		*out_status = RI_INVALID_HANDLE;
		return nullptr;
	}
	if (!it->second.profile) {
		*out_status = RI_NOT_READY;
		return nullptr;
	}
	if (!it->second.import_tracker) {
		it->second.import_tracker.reset(new ProfileImportTracker(profile_id, it->second.profile));
	}
	*out_status = RI_OK;
	return it->second.import_tracker.get();
}

// -----------------------------------------------------------------------------
// 1. History Batch Import DB Task
// -----------------------------------------------------------------------------

class ImportHistoryDBTask final : public history::HistoryDBTask {
public:
	ImportHistoryDBTask(base::WeakPtr<ProfileImportTracker> tracker, uint64_t token,
						std::vector<OwnedHistoryItem> items, uint32_t pre_failed)
		: tracker_(std::move(tracker)), token_(token), items_(std::move(items)),
		  failed_(pre_failed) {}

	~ImportHistoryDBTask() override = default;

	bool RunOnDBThread(history::HistoryBackend *backend, history::HistoryDatabase *db) override {
		if (!backend || !db) {
			failed_ += static_cast<uint32_t>(items_.size());
			status_ = RI_FAILED;
			return true;
		}

		struct CachedUrl {
			history::URLRow row;
			std::unordered_set<int64_t> visit_times_internal;
			bool is_new = false;
			bool has_added_visit = false;
			bool modified = false;
		};

		std::unordered_map<std::string, CachedUrl> cache;
		cache.reserve(items_.size());
		base::Time earliest_visit;

		for (const auto &item : items_) {
			if (!backend->CanAddURL(item.url)) {
				++skipped_;
				continue;
			}

			const std::string key = item.url.spec();
			auto it = cache.find(key);
			if (it == cache.end()) {
				CachedUrl entry;
				history::URLRow existing;
				const history::URLID existing_id = db->GetRowForURL(item.url, &existing);
				if (existing_id != 0) {
					entry.row = existing;
					history::VisitVector visits;
					if (db->GetVisitsForURL(existing_id, &visits)) {
						entry.visit_times_internal.reserve(visits.size());
						for (const auto &v : visits)
							entry.visit_times_internal.insert(v.visit_time.ToInternalValue());
					}
				} else {
					history::URLRow fresh(item.url);
					fresh.set_title(item.title);
					fresh.set_visit_count(0);
					fresh.set_typed_count(0);
					fresh.set_last_visit(item.visit_time);
					fresh.set_hidden(item.hidden);
					const history::URLID added_id = db->AddURL(fresh);
					if (added_id == 0) {
						++failed_;
						continue;
					}
					fresh.set_id(added_id);
					entry.row = fresh;
					entry.is_new = true;
				}
				it = cache.emplace(key, std::move(entry)).first;
			}

			CachedUrl &state = it->second;
			const int64_t visit_ticks = item.visit_time.ToInternalValue();
			if (state.visit_times_internal.contains(visit_ticks)) {
				++skipped_;
				continue;
			}

			const ui::PageTransition transition = ui::PageTransitionFromInt(
				(item.is_typed_visit ? ui::PAGE_TRANSITION_TYPED : ui::PAGE_TRANSITION_LINK) |
				ui::PAGE_TRANSITION_CHAIN_START | ui::PAGE_TRANSITION_CHAIN_END);
			history::VisitRow visit_row(state.row.id(), item.visit_time,
										/*arg_referring_visit=*/0, transition,
										/*arg_segment_id=*/0,
										/*arg_incremented_omnibox_typed_score=*/item.is_typed_visit,
										/*arg_opener_visit=*/0);
			visit_row.source = history::SOURCE_BROWSED;
			if (!db->AddVisit(&visit_row)) {
				if (state.is_new && !state.has_added_visit) {
					db->DeleteURLRow(state.row.id());
					cache.erase(it);
				}
				++failed_;
				continue;
			}

			state.has_added_visit = true;
			state.visit_times_internal.insert(visit_ticks);
			state.row.set_visit_count(std::max(state.row.visit_count() + 1, item.visit_count));
			if (item.is_typed_visit) {
				state.row.set_typed_count(std::max(state.row.typed_count() + 1, item.typed_count));
			} else if (item.typed_count > state.row.typed_count()) {
				state.row.set_typed_count(item.typed_count);
			}
			if (state.row.last_visit().is_null() || item.visit_time >= state.row.last_visit()) {
				state.row.set_last_visit(item.visit_time);
				if (!item.title.empty())
					state.row.set_title(item.title);
			} else if (state.row.title().empty() && !item.title.empty()) {
				state.row.set_title(item.title);
			}
			if (!item.hidden)
				state.row.set_hidden(false);
			state.modified = true;

			if (earliest_visit.is_null() || item.visit_time < earliest_visit)
				earliest_visit = item.visit_time;

			++imported_;
		}

		history::URLRows changed_urls;
		changed_urls.reserve(cache.size());
		for (auto &[_, state] : cache) {
			if (!state.modified)
				continue;
			if (db->UpdateURLRow(state.row.id(), state.row))
				changed_urls.push_back(state.row);
		}

		if (!changed_urls.empty() || !earliest_visit.is_null()) {
			backend->CommitImportedHistory(changed_urls, earliest_visit);
		}
		return true;
	}

	void DoneRunOnMainThread() override {
		if (!tracker_)
			return;
		tracker_->CompletePending(token_, status_, imported_, skipped_, failed_);
	}

private:
	base::WeakPtr<ProfileImportTracker> tracker_;
	uint64_t token_ = 0;
	std::vector<OwnedHistoryItem> items_;
	ri_status status_ = RI_OK;
	uint32_t imported_ = 0;
	uint32_t skipped_ = 0;
	uint32_t failed_ = 0;
};

// Lightweight barrier task scheduled after FaviconService::SetFavicons calls so
// FaviconBackend commits to SQLite before the async completion callback fires.
class CommitBarrierDBTask final : public history::HistoryDBTask {
public:
	CommitBarrierDBTask(base::WeakPtr<ProfileImportTracker> tracker, uint64_t token,
						uint32_t imported, uint32_t skipped, uint32_t failed)
		: tracker_(std::move(tracker)), token_(token), imported_(imported), skipped_(skipped),
		  failed_(failed) {}

	~CommitBarrierDBTask() override = default;

	bool RunOnDBThread(history::HistoryBackend *backend, history::HistoryDatabase *) override {
		if (backend)
			backend->CommitImportedHistory({}, base::Time());
		return true;
	}

	void DoneRunOnMainThread() override {
		if (!tracker_)
			return;
		tracker_->CompletePending(token_, RI_OK, imported_, skipped_, failed_);
	}

private:
	base::WeakPtr<ProfileImportTracker> tracker_;
	uint64_t token_ = 0;
	uint32_t imported_ = 0;
	uint32_t skipped_ = 0;
	uint32_t failed_ = 0;
};

// -----------------------------------------------------------------------------
// 2. Passwords Batch Import Operation
// -----------------------------------------------------------------------------

class PasswordImportOperation final : public ProfileImportTracker::Operation,
									  public password_manager::PasswordStoreConsumer {
public:
	PasswordImportOperation(base::WeakPtr<ProfileImportTracker> tracker, uint64_t op_id,
							uint64_t token,
							scoped_refptr<password_manager::PasswordStoreInterface> store,
							std::vector<password_manager::StoredCredential> credentials,
							uint32_t pre_skipped, uint32_t pre_failed)
		: tracker_(std::move(tracker)), op_id_(op_id), token_(token), store_(std::move(store)),
		  credentials_(std::move(credentials)), skipped_(pre_skipped), failed_(pre_failed) {}

	~PasswordImportOperation() override { weak_.InvalidateWeakPtrs(); }

	void Start() { store_->GetAllLogins(weak_.GetWeakPtr()); }

	void OnGetPasswordStoreResultsOrErrorFrom(
		password_manager::PasswordStoreInterface *,
		base::expected<std::vector<password_manager::StoredCredential>,
					   password_manager::PasswordStoreBackendError>
			results_or_error) override {
		if (!tracker_)
			return;
		if (!results_or_error.has_value()) {
			failed_ += static_cast<uint32_t>(credentials_.size());
			Finish(RI_FAILED);
			return;
		}
		std::set<CredentialKey> existing;
		for (const auto &cred : *results_or_error)
			existing.insert(MakeCredentialKey(cred));

		std::vector<password_manager::StoredCredential> to_add;
		to_add.reserve(credentials_.size());
		for (auto &cred : credentials_) {
			const CredentialKey key = MakeCredentialKey(cred);
			if (existing.contains(key)) {
				++skipped_;
				continue;
			}
			existing.insert(key);
			to_add.push_back(std::move(cred));
		}
		credentials_.clear();

		if (to_add.empty()) {
			Finish(RI_OK);
			return;
		}
		imported_ = static_cast<uint32_t>(to_add.size());
		store_->AddLogins(
			std::move(to_add),
			base::BindOnce(&PasswordImportOperation::OnAddLoginsComplete, weak_.GetWeakPtr()));
	}

private:
	void OnAddLoginsComplete() { Finish(RI_OK); }

	void Finish(ri_status status) {
		if (!tracker_)
			return;
		auto tracker = tracker_;
		const uint64_t op_id = op_id_;
		const uint64_t token = token_;
		const uint32_t imported = imported_;
		const uint32_t skipped = skipped_;
		const uint32_t failed = failed_;
		tracker->RemoveOperation(op_id);
		tracker->CompletePending(token, status, imported, skipped, failed);
	}

	base::WeakPtr<ProfileImportTracker> tracker_;
	uint64_t op_id_ = 0;
	uint64_t token_ = 0;
	scoped_refptr<password_manager::PasswordStoreInterface> store_;
	std::vector<password_manager::StoredCredential> credentials_;
	uint32_t imported_ = 0;
	uint32_t skipped_ = 0;
	uint32_t failed_ = 0;
	base::WeakPtrFactory<PasswordImportOperation> weak_{this};
};

// -----------------------------------------------------------------------------
// 3. Cookies Batch Import Operation
// -----------------------------------------------------------------------------

class CookieImportOperation final : public ProfileImportTracker::Operation {
public:
	CookieImportOperation(base::WeakPtr<ProfileImportTracker> tracker, uint64_t op_id,
						  uint64_t token, network::mojom::CookieManager *cookie_manager,
						  size_t pending_count, uint32_t pre_skipped, uint32_t pre_failed)
		: tracker_(std::move(tracker)), op_id_(op_id), token_(token),
		  cookie_manager_(cookie_manager), remaining_(pending_count), skipped_(pre_skipped),
		  failed_(pre_failed) {}

	~CookieImportOperation() override { weak_.InvalidateWeakPtrs(); }

	base::WeakPtr<CookieImportOperation> GetWeakPtr() { return weak_.GetWeakPtr(); }

	void OnCookieSet(net::CookieAccessResult access_result) {
		if (!tracker_)
			return;
		if (access_result.status.IsInclude()) {
			++imported_;
		} else {
			++failed_;
		}
		if (--remaining_ == 0) {
			if (cookie_manager_) {
				cookie_manager_->FlushCookieStore(
					base::BindOnce(&CookieImportOperation::OnFlushComplete, weak_.GetWeakPtr()));
			} else {
				OnFlushComplete();
			}
		}
	}

private:
	void OnFlushComplete() {
		if (!tracker_)
			return;
		auto tracker = tracker_;
		const uint64_t op_id = op_id_;
		const uint64_t token = token_;
		const uint32_t imported = imported_;
		const uint32_t skipped = skipped_;
		const uint32_t failed = failed_;
		tracker->RemoveOperation(op_id);
		tracker->CompletePending(token, RI_OK, imported, skipped, failed);
	}

	base::WeakPtr<ProfileImportTracker> tracker_;
	uint64_t op_id_ = 0;
	uint64_t token_ = 0;
	raw_ptr<network::mojom::CookieManager> cookie_manager_ = nullptr;
	size_t remaining_ = 0;
	uint32_t imported_ = 0;
	uint32_t skipped_ = 0;
	uint32_t failed_ = 0;
	base::WeakPtrFactory<CookieImportOperation> weak_{this};
};

// -----------------------------------------------------------------------------
// 4. Autofill Batch Import Operation
// -----------------------------------------------------------------------------

class AutofillImportOperation final : public ProfileImportTracker::Operation,
									  public autofill::AddressDataManager::Observer,
									  public autofill::PaymentsDataManager::Observer {
public:
	AutofillImportOperation(base::WeakPtr<ProfileImportTracker> tracker, uint64_t op_id,
							uint64_t token, autofill::PersonalDataManager *pdm,
							std::vector<OwnedAutofillAddress> addresses,
							std::vector<OwnedAutofillCard> cards, uint32_t pre_failed)
		: tracker_(std::move(tracker)), op_id_(op_id), token_(token), pdm_(pdm),
		  addresses_(std::move(addresses)), cards_(std::move(cards)), failed_(pre_failed) {}

	~AutofillImportOperation() override {
		address_obs_.Reset();
		payments_obs_.Reset();
	}

	void Start() {
		auto &adm = pdm_->address_data_manager();
		auto &paydm = pdm_->payments_data_manager();
		if (!addresses_.empty())
			address_obs_.Observe(&adm);
		if (!cards_.empty())
			payments_obs_.Observe(&paydm);
		TryAdvance();
	}

	void OnAddressDataChanged() override { TryAdvance(); }
	void OnPaymentsDataChanged() override { TryAdvance(); }

private:
	void TryAdvance() {
		if (!tracker_ || !pdm_)
			return;
		auto &adm = pdm_->address_data_manager();
		auto &paydm = pdm_->payments_data_manager();

		if (!applied_) {
			const bool addr_ready = addresses_.empty() || adm.has_initial_load_finished();
			const bool pay_ready = cards_.empty() || paydm.is_payments_data_loaded();
			if (!addr_ready || !pay_ready)
				return;

			applied_ = true;
			ApplyAddresses(adm);
			ApplyCards(paydm);
		}

		const bool addr_done = addresses_.empty() || !adm.IsAwaitingPendingAddressChanges();
		const bool pay_done = cards_.empty() || !paydm.HasPendingPaymentQueries();
		if (!addr_done || !pay_done)
			return;

		address_obs_.Reset();
		payments_obs_.Reset();

		auto tracker = tracker_;
		const uint64_t op_id = op_id_;
		const uint64_t token = token_;
		const uint32_t imported = imported_;
		const uint32_t skipped = skipped_;
		const uint32_t failed = failed_;
		tracker->RemoveOperation(op_id);
		tracker->PostCompletion(token, RI_OK, imported, skipped, failed);
	}

	void ApplyAddresses(autofill::AddressDataManager &adm) {
		if (addresses_.empty())
			return;
		if (!adm.IsAutofillProfileEnabled()) {
			skipped_ += static_cast<uint32_t>(addresses_.size());
			addresses_.clear();
			return;
		}
		std::vector<autofill::AutofillProfile> existing_copies;
		for (const auto *existing : adm.GetProfiles()) {
			if (existing)
				existing_copies.push_back(*existing);
		}
		for (const auto &item : addresses_) {
			autofill::AutofillProfile profile(
				autofill::AutofillProfile::RecordType::kLocalOrSyncable,
				autofill::AddressCountryCode(item.country_code));
			if (!item.full_name.empty())
				profile.SetRawInfo(autofill::NAME_FULL, item.full_name);
			if (!item.company_name.empty())
				profile.SetRawInfo(autofill::COMPANY_NAME, item.company_name);
			if (!item.street_address.empty())
				profile.SetRawInfo(autofill::ADDRESS_HOME_STREET_ADDRESS, item.street_address);
			if (!item.city.empty())
				profile.SetRawInfo(autofill::ADDRESS_HOME_CITY, item.city);
			if (!item.state.empty())
				profile.SetRawInfo(autofill::ADDRESS_HOME_STATE, item.state);
			if (!item.postal_code.empty())
				profile.SetRawInfo(autofill::ADDRESS_HOME_ZIP, item.postal_code);
			if (!item.phone_number.empty())
				profile.SetRawInfo(autofill::PHONE_HOME_WHOLE_NUMBER, item.phone_number);
			if (!item.email_address.empty())
				profile.SetRawInfo(autofill::EMAIL_ADDRESS, item.email_address);
			profile.FinalizeAfterImport();

			bool duplicate = false;
			for (const auto &existing : existing_copies) {
				if (existing.Compare(profile) == 0) {
					duplicate = true;
					break;
				}
			}
			if (duplicate) {
				++skipped_;
				continue;
			}
			existing_copies.push_back(profile);
			adm.AddProfile(profile);
			++imported_;
		}
	}

	void ApplyCards(autofill::PaymentsDataManager &paydm) {
		if (cards_.empty())
			return;
		if (!paydm.IsAutofillPaymentMethodsEnabled()) {
			skipped_ += static_cast<uint32_t>(cards_.size());
			cards_.clear();
			return;
		}
		std::vector<autofill::CreditCard> existing_copies;
		for (const auto *existing : paydm.GetLocalCreditCards()) {
			if (existing)
				existing_copies.push_back(*existing);
		}
		for (const auto &item : cards_) {
			autofill::CreditCard card;
			if (!item.name_on_card.empty())
				card.SetRawInfo(autofill::CREDIT_CARD_NAME_FULL, item.name_on_card);
			card.SetNumber(item.card_number_digits);
			if (item.expiration_month > 0)
				card.SetExpirationMonth(item.expiration_month);
			if (item.expiration_year > 0)
				card.SetExpirationYear(item.expiration_year);
			if (!item.nickname.empty() && autofill::CreditCard::IsNicknameValid(item.nickname))
				card.SetNickname(item.nickname);

			bool duplicate = false;
			for (const auto &existing : existing_copies) {
				if (existing.Compare(card) == 0) {
					duplicate = true;
					break;
				}
			}
			if (duplicate) {
				++skipped_;
				continue;
			}
			existing_copies.push_back(card);
			paydm.AddCreditCard(card);
			++imported_;
		}
	}

	base::WeakPtr<ProfileImportTracker> tracker_;
	uint64_t op_id_ = 0;
	uint64_t token_ = 0;
	raw_ptr<autofill::PersonalDataManager> pdm_ = nullptr;
	std::vector<OwnedAutofillAddress> addresses_;
	std::vector<OwnedAutofillCard> cards_;
	bool applied_ = false;
	uint32_t imported_ = 0;
	uint32_t skipped_ = 0;
	uint32_t failed_ = 0;
	base::ScopedObservation<autofill::AddressDataManager, autofill::AddressDataManager::Observer>
		address_obs_{this};
	base::ScopedObservation<autofill::PaymentsDataManager, autofill::PaymentsDataManager::Observer>
		payments_obs_{this};
};

// -----------------------------------------------------------------------------
// 5. Search Engines Batch Import Helper
// -----------------------------------------------------------------------------

void ApplySearchEngines(base::WeakPtr<ProfileImportTracker> tracker, uint64_t sub_id,
						uint64_t token, std::vector<OwnedSearchEngineItem> items,
						uint32_t pre_failed) {
	if (!tracker)
		return;
	if (sub_id != 0)
		tracker->RemoveTemplateURLSubscription(sub_id);

	TemplateURLService *service = TemplateURLServiceFactory::GetForProfile(tracker->profile());
	if (!service || !service->loaded()) {
		tracker->PostCompletion(token, RI_FAILED, 0, 0,
								pre_failed + static_cast<uint32_t>(items.size()));
		return;
	}

	std::unordered_map<std::string, TemplateURL *> by_keyword;
	std::unordered_map<std::string, TemplateURL *> by_url;
	for (TemplateURL *turl : service->GetTemplateURLs()) {
		if (!turl)
			continue;
		const std::string kw = NormalizeSearchKeyword(base::UTF16ToUTF8(turl->keyword()));
		if (!kw.empty())
			by_keyword.emplace(kw, turl);
		if (!turl->url().empty())
			by_url.emplace(turl->url(), turl);
	}

	uint32_t imported = 0;
	uint32_t skipped = 0;
	uint32_t failed = pre_failed;

	for (const auto &item : items) {
		TemplateURL *existing = nullptr;
		if (auto it = by_keyword.find(item.normalized_keyword); it != by_keyword.end()) {
			existing = it->second;
		} else if (auto url_it = by_url.find(item.search_url); url_it != by_url.end()) {
			existing = url_it->second;
		}

		if (existing) {
			++skipped;
			if (item.set_as_default && service->CanMakeDefault(existing))
				service->SetUserSelectedDefaultSearchProvider(existing);
			continue;
		}

		TemplateURLData data;
		data.SetShortName(item.short_name.empty() ? item.keyword : item.short_name);
		data.SetKeyword(item.keyword);
		data.SetURL(item.search_url);
		if (!item.suggest_url.empty())
			data.suggestions_url = item.suggest_url;
		if (item.favicon_url.is_valid())
			data.favicon_url = item.favicon_url;
		data.safe_for_autoreplace = false;
		data.is_active = TemplateURLData::ActiveStatus::kTrue;

		TemplateURL *added = service->Add(std::make_unique<TemplateURL>(data));
		if (!added) {
			++failed;
			continue;
		}
		++imported;
		by_keyword.emplace(item.normalized_keyword, added);
		by_url.emplace(item.search_url, added);
		if (item.set_as_default && service->CanMakeDefault(added))
			service->SetUserSelectedDefaultSearchProvider(added);
	}

	tracker->PostCompletion(token, RI_OK, imported, skipped, failed);
}

// -----------------------------------------------------------------------------
// 6. Extensions Batch Import Helper
// -----------------------------------------------------------------------------

void ApplyExtensionsImport(base::WeakPtr<ProfileImportTracker> tracker, uint64_t token,
						   std::vector<OwnedExtensionItem> items, uint32_t pre_failed) {
	if (!tracker)
		return;
	Profile *profile = tracker->profile();
	auto *registry = extensions::ExtensionRegistry::Get(profile);
	auto *pending = extensions::PendingExtensionManager::Get(profile);
	auto *extension_prefs = extensions::ExtensionPrefs::Get(profile);
	if (!registry || !pending || !extension_prefs) {
		tracker->CompletePending(token, RI_FAILED, 0, 0,
								 pre_failed + static_cast<uint32_t>(items.size()));
		return;
	}

	uint32_t imported = 0;
	uint32_t skipped = 0;
	uint32_t failed = pre_failed;
	std::set<std::string> seen_ids;
	std::list<extensions::ExtensionId> queued_ids;
	std::vector<const OwnedExtensionItem *> pin_requests;

	for (const auto &item : items) {
		if (!seen_ids.insert(item.extension_id).second) {
			++skipped;
			continue;
		}
		if (item.pinned)
			pin_requests.push_back(&item);

		const bool already_installed =
			registry->GetExtensionById(item.extension_id,
									   extensions::ExtensionRegistry::EVERYTHING) != nullptr;
		const bool already_pending = pending->IsIdPending(item.extension_id);
		if (already_installed || already_pending) {
			++skipped;
			continue;
		}

		if (pending->AddFromExtensionImport(item.extension_id, item.update_url,
											&AllowImportedExtension)) {
			queued_ids.push_back(item.extension_id);
			++imported;
		} else {
			++failed;
		}
	}

	// Restore requested toolbar pin flags and relative ordering via ExtensionPrefs
	// so ToolbarActionsModel reflects pinned order for both loaded and pending IDs.
	if (!pin_requests.empty()) {
		(void)ToolbarActionsModel::Get(profile);
		std::stable_sort(pin_requests.begin(), pin_requests.end(),
						 [](const OwnedExtensionItem *a, const OwnedExtensionItem *b) {
							 const bool a_has_index = a->pinned_index >= 0;
							 const bool b_has_index = b->pinned_index >= 0;
							 if (a_has_index != b_has_index)
								 return a_has_index;
							 if (a_has_index && a->pinned_index != b->pinned_index)
								 return a->pinned_index < b->pinned_index;
							 return a->original_order < b->original_order;
						 });

		extensions::ExtensionIdList pinned_list = extension_prefs->GetPinnedExtensions();
		bool changed = false;
		for (const auto *req : pin_requests) {
			if (std::find(pinned_list.begin(), pinned_list.end(), req->extension_id) ==
				pinned_list.end()) {
				pinned_list.push_back(req->extension_id);
				changed = true;
			}
		}
		if (changed)
			extension_prefs->SetPinnedExtensions(pinned_list);
	}

	if (!queued_ids.empty()) {
		auto *updater = extensions::ExtensionUpdater::Get(profile);
		if (updater && updater->enabled()) {
			extensions::ExtensionUpdater::CheckParams params;
			params.ids = std::move(queued_ids);
			params.install_immediately = true;
			params.fetch_priority = extensions::DownloadFetchPriority::kForeground;
			updater->CheckNow(std::move(params));
		}
	}

	tracker->CompletePending(token, RI_OK, imported, skipped, failed);
}

} // namespace

// -----------------------------------------------------------------------------
// Lifecycle cleanup
// -----------------------------------------------------------------------------

std::vector<PendingImportCancellation> ShutdownImportsForProfile(ri_handle profile_id) {
	auto &e = Engine::Get();
	std::unique_ptr<ProfileImportTracker, ProfileImportTrackerDeleter> tracker;
	auto it = e.profiles.find(profile_id);
	if (it != e.profiles.end())
		tracker = std::move(it->second.import_tracker);
	if (!tracker)
		return {};
	return tracker->DetachAndTakePending();
}

std::vector<PendingImportCancellation> ShutdownAllImports() {
	auto &e = Engine::Get();
	std::vector<std::unique_ptr<ProfileImportTracker, ProfileImportTrackerDeleter>> trackers;
	for (auto &[_, lease] : e.profiles) {
		if (lease.import_tracker)
			trackers.push_back(std::move(lease.import_tracker));
	}
	std::vector<PendingImportCancellation> cancelled;
	for (auto &tracker : trackers) {
		auto batch = tracker->DetachAndTakePending();
		cancelled.insert(cancelled.end(), std::make_move_iterator(batch.begin()),
						 std::make_move_iterator(batch.end()));
	}
	return cancelled;
}

void DeliverCancelledImports(std::vector<PendingImportCancellation> cancelled) {
	for (auto &req : cancelled) {
		if (!req.callback)
			continue;
		ri_import_result result{};
		result.struct_size = sizeof(result);
		result.profile = req.profile;
		result.request_id = req.request_id;
		result.status = RI_CANCELLED;
		void *ctx = req.context;
		req.context = nullptr;
		req.callback(ctx, &result);
	}
}

// -----------------------------------------------------------------------------
// Public C ABI v2 Handlers
// -----------------------------------------------------------------------------

ri_status ProfileImportHistory(ri_handle profile, uint64_t request_id,
							   const ri_import_history_entry *entries, size_t count,
							   ri_import_callback callback, void *context) {
	ri_status status = RI_OK;
	ProfileImportTracker *tracker = EnsureImportTracker(profile, &status);
	if (!tracker)
		return status;
	if (!callback || (count > 0 && !entries))
		return RI_INVALID_ARGUMENT;

	if (count == 0) {
		const uint64_t token = tracker->RegisterPending(request_id, callback, context);
		tracker->PostCompletion(token, RI_OK, 0, 0, 0);
		return RI_OK;
	}

	history::HistoryService *history_service = HistoryServiceFactory::GetForProfile(
		tracker->profile(), ServiceAccessType::EXPLICIT_ACCESS);
	if (!history_service)
		return RI_NOT_READY;

	std::vector<OwnedHistoryItem> items;
	items.reserve(count);
	uint32_t pre_failed = 0;
	constexpr size_t kMinHistoryEntrySize =
		offsetof(ri_import_history_entry, hidden) + sizeof(ri_import_history_entry::hidden);
	constexpr size_t kTransitionHistoryEntrySize =
		offsetof(ri_import_history_entry, transition) + sizeof(ri_import_history_entry::transition);

	const auto entry_span =
		UNSAFE_BUFFERS(base::span<const ri_import_history_entry>(entries, count));
	for (const auto &src : entry_span) {
		if (src.struct_size < kMinHistoryEntrySize || !src.url || !base::IsStringUTF8(src.url) ||
			src.visit_time_us <= 0) {
			++pre_failed;
			continue;
		}
		GURL parsed(src.url);
		if (!parsed.is_valid()) {
			++pre_failed;
			continue;
		}
		std::string title_utf8;
		if (!OptionalUTF8(src.title, &title_utf8)) {
			++pre_failed;
			continue;
		}
		bool is_typed_visit = false;
		if (src.struct_size >= kTransitionHistoryEntrySize) {
			if (src.transition != RI_HISTORY_VISIT_DEFAULT &&
				src.transition != RI_HISTORY_VISIT_LINK &&
				src.transition != RI_HISTORY_VISIT_TYPED) {
				++pre_failed;
				continue;
			}
			is_typed_visit = (src.transition == RI_HISTORY_VISIT_TYPED);
		}
		OwnedHistoryItem item;
		item.url = std::move(parsed);
		item.title = base::UTF8ToUTF16(title_utf8);
		item.visit_time = TimeFromUnixMicros(src.visit_time_us);
		item.visit_count = std::max<int32_t>(1, src.visit_count);
		item.typed_count = std::max<int32_t>(0, src.typed_count);
		item.hidden = src.hidden != 0;
		item.is_typed_visit = is_typed_visit;
		items.push_back(std::move(item));
	}

	const uint64_t token = tracker->RegisterPending(request_id, callback, context);
	if (items.empty()) {
		tracker->PostCompletion(token, RI_OK, 0, 0, pre_failed);
		return RI_OK;
	}

	auto task = std::make_unique<ImportHistoryDBTask>(tracker->GetWeakPtr(), token,
													  std::move(items), pre_failed);
	history_service->ScheduleDBTask(FROM_HERE, std::move(task), tracker->task_tracker());
	return RI_OK;
}

ri_status ProfileImportFavicons(ri_handle profile, uint64_t request_id,
								const ri_import_favicon_entry *entries, size_t count,
								ri_import_callback callback, void *context) {
	ri_status status = RI_OK;
	ProfileImportTracker *tracker = EnsureImportTracker(profile, &status);
	if (!tracker)
		return status;
	if (!callback || (count > 0 && !entries))
		return RI_INVALID_ARGUMENT;

	if (count == 0) {
		const uint64_t token = tracker->RegisterPending(request_id, callback, context);
		tracker->PostCompletion(token, RI_OK, 0, 0, 0);
		return RI_OK;
	}

	favicon::FaviconService *favicon_service = FaviconServiceFactory::GetForProfile(
		tracker->profile(), ServiceAccessType::EXPLICIT_ACCESS);
	history::HistoryService *history_service = HistoryServiceFactory::GetForProfile(
		tracker->profile(), ServiceAccessType::EXPLICIT_ACCESS);
	if (!favicon_service || !history_service)
		return RI_NOT_READY;

	uint32_t imported = 0;
	uint32_t skipped = 0;
	uint32_t failed = 0;
	std::set<std::pair<std::string, std::string>> seen_pairs;

	const auto entry_span =
		UNSAFE_BUFFERS(base::span<const ri_import_favicon_entry>(entries, count));
	for (const auto &src : entry_span) {
		if (src.struct_size < sizeof(ri_import_favicon_entry) || !src.page_url ||
			!base::IsStringUTF8(src.page_url) || !src.image_bytes || src.image_bytes_size == 0) {
			++failed;
			continue;
		}
		GURL page_url(src.page_url);
		if (!page_url.is_valid()) {
			++failed;
			continue;
		}
		std::string icon_url_str;
		if (!OptionalUTF8(src.icon_url, &icon_url_str)) {
			++failed;
			continue;
		}
		GURL icon_url = icon_url_str.empty()
							? page_url.DeprecatedGetOriginAsURL().Resolve("/favicon.ico")
							: GURL(icon_url_str);
		if (!icon_url.is_valid()) {
			++failed;
			continue;
		}
		if (!seen_pairs.emplace(page_url.spec(), icon_url.spec()).second) {
			++skipped;
			continue;
		}

		const auto image_span =
			UNSAFE_BUFFERS(base::span<const uint8_t>(src.image_bytes, src.image_bytes_size));
		gfx::Image image = BuildFaviconImageFromBytes(image_span);
		if (image.IsEmpty()) {
			++failed;
			continue;
		}

		favicon_service->SetFavicons({page_url}, icon_url, favicon_base::IconType::kFavicon, image);
		++imported;
	}

	const uint64_t token = tracker->RegisterPending(request_id, callback, context);
	if (imported == 0) {
		tracker->PostCompletion(token, RI_OK, 0, skipped, failed);
		return RI_OK;
	}

	// Barrier task on the HistoryBackend thread ensures all preceding SetFavicons
	// writes are committed to Favicons SQLite before invoking callback.
	auto barrier = std::make_unique<CommitBarrierDBTask>(tracker->GetWeakPtr(), token, imported,
														 skipped, failed);
	history_service->ScheduleDBTask(FROM_HERE, std::move(barrier), tracker->task_tracker());
	return RI_OK;
}

ri_status ProfileImportExtensions(ri_handle profile, uint64_t request_id,
								  const ri_import_extension_entry *entries, size_t count,
								  ri_import_callback callback, void *context) {
	ri_status status = RI_OK;
	ProfileImportTracker *tracker = EnsureImportTracker(profile, &status);
	if (!tracker)
		return status;
	if (!callback || (count > 0 && !entries))
		return RI_INVALID_ARGUMENT;

	if (count == 0) {
		const uint64_t token = tracker->RegisterPending(request_id, callback, context);
		tracker->PostCompletion(token, RI_OK, 0, 0, 0);
		return RI_OK;
	}

	auto *system = extensions::ExtensionSystem::Get(tracker->profile());
	if (!system)
		return RI_NOT_READY;

	std::vector<OwnedExtensionItem> items;
	items.reserve(count);
	uint32_t pre_failed = 0;

	const auto entry_span =
		UNSAFE_BUFFERS(base::span<const ri_import_extension_entry>(entries, count));
	for (size_t i = 0; i < entry_span.size(); ++i) {
		const auto &src = entry_span[i];
		if (src.struct_size < sizeof(ri_import_extension_entry) || !src.extension_id ||
			!base::IsStringUTF8(src.extension_id)) {
			++pre_failed;
			continue;
		}
		std::string ext_id(src.extension_id);
		if (!crx_file::id_util::IdIsValid(ext_id)) {
			++pre_failed;
			continue;
		}
		std::string update_url_str;
		if (!OptionalUTF8(src.update_url, &update_url_str)) {
			++pre_failed;
			continue;
		}
		GURL update_url = update_url_str.empty() ? extension_urls::GetDefaultWebstoreUpdateUrl()
												 : GURL(update_url_str);
		if (!IsAllowedImportedExtensionUpdateUrl(update_url)) {
			++pre_failed;
			continue;
		}
		OwnedExtensionItem item;
		item.extension_id = std::move(ext_id);
		item.update_url = std::move(update_url);
		item.pinned = src.pinned != 0;
		item.pinned_index = src.pinned_index;
		item.original_order = i;
		items.push_back(std::move(item));
	}

	const uint64_t token = tracker->RegisterPending(request_id, callback, context);
	if (items.empty()) {
		tracker->PostCompletion(token, RI_OK, 0, 0, pre_failed);
		return RI_OK;
	}

	system->ready().Post(FROM_HERE, base::BindOnce(&ApplyExtensionsImport, tracker->GetWeakPtr(),
												   token, std::move(items), pre_failed));
	return RI_OK;
}

ri_status ProfileImportPasswords(ri_handle profile, uint64_t request_id,
								 const ri_import_password_entry *entries, size_t count,
								 ri_import_callback callback, void *context) {
	ri_status status = RI_OK;
	ProfileImportTracker *tracker = EnsureImportTracker(profile, &status);
	if (!tracker)
		return status;
	if (!callback || (count > 0 && !entries))
		return RI_INVALID_ARGUMENT;

	if (count == 0) {
		const uint64_t token = tracker->RegisterPending(request_id, callback, context);
		tracker->PostCompletion(token, RI_OK, 0, 0, 0);
		return RI_OK;
	}

	scoped_refptr<password_manager::PasswordStoreInterface> store =
		ProfilePasswordStoreFactory::GetForProfile(tracker->profile(),
												   ServiceAccessType::EXPLICIT_ACCESS);
	if (!store)
		return RI_NOT_READY;

	const base::Time now = base::Time::Now();
	std::vector<password_manager::StoredCredential> credentials;
	credentials.reserve(count);
	std::set<CredentialKey> batch_keys;
	uint32_t pre_skipped = 0;
	uint32_t pre_failed = 0;

	const auto entry_span =
		UNSAFE_BUFFERS(base::span<const ri_import_password_entry>(entries, count));
	for (const auto &src : entry_span) {
		if (src.struct_size < sizeof(ri_import_password_entry)) {
			++pre_failed;
			continue;
		}
		std::string origin_str, realm_str, action_str, user_el, user, pass_el, pass, note;
		if (!OptionalUTF8(src.origin_url, &origin_str) ||
			!OptionalUTF8(src.signon_realm, &realm_str) ||
			!OptionalUTF8(src.action_url, &action_str) ||
			!OptionalUTF8(src.username_element, &user_el) || !OptionalUTF8(src.username, &user) ||
			!OptionalUTF8(src.password_element, &pass_el) || !OptionalUTF8(src.password, &pass) ||
			!OptionalUTF8(src.note, &note)) {
			++pre_failed;
			continue;
		}
		GURL origin_url(origin_str);
		if (!origin_url.is_valid()) {
			++pre_failed;
			continue;
		}
		if (realm_str.empty())
			realm_str = origin_url.DeprecatedGetOriginAsURL().spec();
		if (realm_str.empty()) {
			++pre_failed;
			continue;
		}
		const bool blocked = src.blocked_by_user != 0;
		if (!blocked && pass.empty()) {
			++pre_failed;
			continue;
		}

		password_manager::StoredCredential cred;
		cred.scheme = password_manager::PasswordForm::Scheme::kHtml;
		cred.signon_realm = std::move(realm_str);
		cred.url = std::move(origin_url);
		if (!action_str.empty()) {
			GURL action_url(action_str);
			if (action_url.is_valid())
				cred.action = std::move(action_url);
		}
		cred.username_element = base::UTF8ToUTF16(user_el);
		cred.password_element = base::UTF8ToUTF16(pass_el);
		cred.blocked_by_user = blocked;
		if (!blocked) {
			cred.username_value = base::UTF8ToUTF16(user);
			cred.password_value = password_manager::PasswordString(base::UTF8ToUTF16(pass));
		}
		cred.type = password_manager::PasswordForm::Type::kImported;
		cred.in_store = password_manager::PasswordForm::Store::kProfileStore;
		cred.date_created = src.date_created_us > 0 ? TimeFromUnixMicros(src.date_created_us) : now;
		cred.date_last_used = src.date_last_used_us > 0 ? TimeFromUnixMicros(src.date_last_used_us)
														: cred.date_created;
		cred.date_password_modified = cred.date_created;
		if (!note.empty())
			cred.SetPasswordNote(base::UTF8ToUTF16(note));

		const CredentialKey key = MakeCredentialKey(cred);
		if (!batch_keys.insert(key).second) {
			++pre_skipped;
			continue;
		}
		credentials.push_back(std::move(cred));
	}

	const uint64_t token = tracker->RegisterPending(request_id, callback, context);
	if (credentials.empty()) {
		tracker->PostCompletion(token, RI_OK, 0, pre_skipped, pre_failed);
		return RI_OK;
	}

	const uint64_t op_id = tracker->AllocateOperationId();
	auto op = std::make_unique<PasswordImportOperation>(tracker->GetWeakPtr(), op_id, token,
														std::move(store), std::move(credentials),
														pre_skipped, pre_failed);
	auto *raw_op = op.get();
	tracker->StoreOperation(op_id, std::move(op));
	raw_op->Start();
	return RI_OK;
}

ri_status ProfileImportCookies(ri_handle profile, uint64_t request_id,
							   const ri_import_cookie_entry *entries, size_t count,
							   ri_import_callback callback, void *context) {
	ri_status status = RI_OK;
	ProfileImportTracker *tracker = EnsureImportTracker(profile, &status);
	if (!tracker)
		return status;
	if (!callback || (count > 0 && !entries))
		return RI_INVALID_ARGUMENT;

	if (count == 0) {
		const uint64_t token = tracker->RegisterPending(request_id, callback, context);
		tracker->PostCompletion(token, RI_OK, 0, 0, 0);
		return RI_OK;
	}

	content::StoragePartition *partition = tracker->profile()->GetDefaultStoragePartition();
	network::mojom::CookieManager *cookie_manager =
		partition ? partition->GetCookieManagerForBrowserProcess() : nullptr;
	if (!cookie_manager)
		return RI_NOT_READY;

	const base::Time now = base::Time::Now();
	std::vector<std::pair<std::unique_ptr<net::CanonicalCookie>, GURL>> prepared;
	prepared.reserve(count);
	uint32_t pre_skipped = 0;
	uint32_t pre_failed = 0;

	const auto entry_span =
		UNSAFE_BUFFERS(base::span<const ri_import_cookie_entry>(entries, count));
	for (const auto &src : entry_span) {
		if (src.struct_size < sizeof(ri_import_cookie_entry)) {
			++pre_failed;
			continue;
		}
		std::string url_str, name, value, domain, path, partition_site;
		if (!OptionalUTF8(src.url, &url_str) || !OptionalUTF8(src.name, &name) ||
			!OptionalUTF8(src.value, &value) || !OptionalUTF8(src.domain, &domain) ||
			!OptionalUTF8(src.path, &path) ||
			!OptionalUTF8(src.partition_top_level_site, &partition_site)) {
			++pre_failed;
			continue;
		}
		if (name.empty()) {
			++pre_failed;
			continue;
		}
		if (path.empty())
			path = "/";

		GURL source_url;
		if (!url_str.empty()) {
			source_url = GURL(url_str);
		} else if (!domain.empty()) {
			std::string host = domain[0] == '.' ? domain.substr(1) : domain;
			const std::string scheme = src.secure ? "https://" : "http://";
			source_url = GURL(scheme + host + path);
		}
		if (!source_url.is_valid() || !source_url.SchemeIsHTTPOrHTTPS()) {
			++pre_failed;
			continue;
		}

		const base::Time creation =
			src.creation_time_us > 0 ? TimeFromUnixMicros(src.creation_time_us) : now;
		const base::Time expiration =
			src.expiry_time_us > 0 ? TimeFromUnixMicros(src.expiry_time_us) : base::Time();
		const base::Time last_access =
			src.last_access_time_us > 0 ? TimeFromUnixMicros(src.last_access_time_us) : now;

		if (!expiration.is_null() && expiration <= now) {
			++pre_skipped;
			continue;
		}

		std::optional<net::CookiePartitionKey> partition_key;
		if (!partition_site.empty()) {
			auto parsed_key = net::CookiePartitionKey::FromUntrustedInput(
				partition_site, src.partition_has_cross_site_ancestor != 0);
			if (!parsed_key.has_value()) {
				++pre_failed;
				continue;
			}
			partition_key = std::move(*parsed_key);
		}

		net::CookieInclusionStatus inclusion_status;
		auto cookie = net::CanonicalCookie::CreateSanitizedCookie(
			source_url, name, value, domain, path, creation, expiration, last_access,
			src.secure != 0, src.http_only != 0, ToNetSameSite(src.same_site),
			net::COOKIE_PRIORITY_DEFAULT, partition_key, &inclusion_status);
		if (!cookie) {
			++pre_failed;
			continue;
		}
		prepared.emplace_back(std::move(cookie), std::move(source_url));
	}

	const uint64_t token = tracker->RegisterPending(request_id, callback, context);
	if (prepared.empty()) {
		tracker->PostCompletion(token, RI_OK, 0, pre_skipped, pre_failed);
		return RI_OK;
	}

	net::CookieOptions options;
	options.set_include_httponly();
	options.set_same_site_cookie_context(
		net::CookieOptions::SameSiteCookieContext::MakeInclusive());

	const uint64_t op_id = tracker->AllocateOperationId();
	auto op =
		std::make_unique<CookieImportOperation>(tracker->GetWeakPtr(), op_id, token, cookie_manager,
												prepared.size(), pre_skipped, pre_failed);
	auto weak_op = op->GetWeakPtr();
	tracker->StoreOperation(op_id, std::move(op));

	for (auto &[cookie, source_url] : prepared) {
		cookie_manager->SetCanonicalCookie(
			*cookie, source_url, options,
			base::BindOnce(&CookieImportOperation::OnCookieSet, weak_op));
	}
	return RI_OK;
}

ri_status ProfileImportSearchEngines(ri_handle profile, uint64_t request_id,
									 const ri_import_search_engine_entry *entries, size_t count,
									 ri_import_callback callback, void *context) {
	ri_status status = RI_OK;
	ProfileImportTracker *tracker = EnsureImportTracker(profile, &status);
	if (!tracker)
		return status;
	if (!callback || (count > 0 && !entries))
		return RI_INVALID_ARGUMENT;

	if (count == 0) {
		const uint64_t token = tracker->RegisterPending(request_id, callback, context);
		tracker->PostCompletion(token, RI_OK, 0, 0, 0);
		return RI_OK;
	}

	TemplateURLService *service = TemplateURLServiceFactory::GetForProfile(tracker->profile());
	if (!service)
		return RI_NOT_READY;

	std::vector<OwnedSearchEngineItem> items;
	items.reserve(count);
	uint32_t pre_failed = 0;

	const auto entry_span =
		UNSAFE_BUFFERS(base::span<const ri_import_search_engine_entry>(entries, count));
	for (const auto &src : entry_span) {
		if (src.struct_size < sizeof(ri_import_search_engine_entry)) {
			++pre_failed;
			continue;
		}
		std::string short_name, keyword, search_url, suggest_url, favicon_url;
		if (!OptionalUTF8(src.short_name, &short_name) || !OptionalUTF8(src.keyword, &keyword) ||
			!OptionalUTF8(src.search_url, &search_url) ||
			!OptionalUTF8(src.suggest_url, &suggest_url) ||
			!OptionalUTF8(src.favicon_url, &favicon_url)) {
			++pre_failed;
			continue;
		}
		const std::string normalized_kw = NormalizeSearchKeyword(keyword);
		if (normalized_kw.empty() || !IsValidSearchURLTemplate(search_url)) {
			++pre_failed;
			continue;
		}
		OwnedSearchEngineItem item;
		item.short_name = base::UTF8ToUTF16(short_name);
		item.keyword = base::UTF8ToUTF16(base::TrimWhitespaceASCII(keyword, base::TRIM_ALL));
		item.normalized_keyword = normalized_kw;
		item.search_url = std::move(search_url);
		if (!suggest_url.empty() && IsValidSearchURLTemplate(suggest_url))
			item.suggest_url = std::move(suggest_url);
		if (!favicon_url.empty()) {
			GURL parsed_favicon(favicon_url);
			if (parsed_favicon.is_valid())
				item.favicon_url = std::move(parsed_favicon);
		}
		item.set_as_default = src.set_as_default != 0;
		items.push_back(std::move(item));
	}

	const uint64_t token = tracker->RegisterPending(request_id, callback, context);
	if (items.empty()) {
		tracker->PostCompletion(token, RI_OK, 0, 0, pre_failed);
		return RI_OK;
	}

	if (service->loaded()) {
		base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
			FROM_HERE, base::BindOnce(&ApplySearchEngines, tracker->GetWeakPtr(), /*sub_id=*/0,
									  token, std::move(items), pre_failed));
		return RI_OK;
	}

	const uint64_t sub_id = tracker->AllocateSubscriptionId();
	base::WeakPtr<ProfileImportTracker> weak_tracker = tracker->GetWeakPtr();
	auto sub = service->RegisterOnLoadedCallback(base::BindOnce(
		&ApplySearchEngines, weak_tracker, sub_id, token, std::move(items), pre_failed));
	if (sub)
		tracker->StoreTemplateURLSubscription(sub_id, std::move(sub));
	service->Load();
	if (weak_tracker && service->loaded())
		weak_tracker->RemoveTemplateURLSubscription(sub_id);
	return RI_OK;
}

ri_status ProfileImportAutofill(ri_handle profile, uint64_t request_id,
								const ri_import_autofill_address *addresses, size_t address_count,
								const ri_import_autofill_card *cards, size_t card_count,
								ri_import_callback callback, void *context) {
	ri_status status = RI_OK;
	ProfileImportTracker *tracker = EnsureImportTracker(profile, &status);
	if (!tracker)
		return status;
	if (!callback || (address_count > 0 && !addresses) || (card_count > 0 && !cards))
		return RI_INVALID_ARGUMENT;

	if (address_count == 0 && card_count == 0) {
		const uint64_t token = tracker->RegisterPending(request_id, callback, context);
		tracker->PostCompletion(token, RI_OK, 0, 0, 0);
		return RI_OK;
	}

	autofill::PersonalDataManager *pdm =
		autofill::PersonalDataManagerFactory::GetForBrowserContext(tracker->profile());
	if (!pdm)
		return RI_NOT_READY;

	std::vector<OwnedAutofillAddress> owned_addresses;
	owned_addresses.reserve(address_count);
	std::vector<OwnedAutofillCard> owned_cards;
	owned_cards.reserve(card_count);
	uint32_t pre_failed = 0;

	const auto addr_span =
		address_count > 0
			? UNSAFE_BUFFERS(base::span<const ri_import_autofill_address>(addresses, address_count))
			: base::span<const ri_import_autofill_address>();
	for (const auto &src : addr_span) {
		if (src.struct_size < sizeof(ri_import_autofill_address)) {
			++pre_failed;
			continue;
		}
		std::string full_name, company, street, city, state, postal, country, phone, email;
		if (!OptionalUTF8(src.full_name, &full_name) || !OptionalUTF8(src.company_name, &company) ||
			!OptionalUTF8(src.street_address, &street) || !OptionalUTF8(src.city, &city) ||
			!OptionalUTF8(src.state, &state) || !OptionalUTF8(src.postal_code, &postal) ||
			!OptionalUTF8(src.country_code, &country) || !OptionalUTF8(src.phone_number, &phone) ||
			!OptionalUTF8(src.email_address, &email)) {
			++pre_failed;
			continue;
		}
		if (full_name.empty() && company.empty() && street.empty() && city.empty() &&
			phone.empty() && email.empty()) {
			++pre_failed;
			continue;
		}
		OwnedAutofillAddress addr;
		addr.full_name = base::UTF8ToUTF16(full_name);
		addr.company_name = base::UTF8ToUTF16(company);
		addr.street_address = base::UTF8ToUTF16(street);
		addr.city = base::UTF8ToUTF16(city);
		addr.state = base::UTF8ToUTF16(state);
		addr.postal_code = base::UTF8ToUTF16(postal);
		addr.country_code = NormalizeCountryCode(country);
		addr.phone_number = base::UTF8ToUTF16(phone);
		addr.email_address = base::UTF8ToUTF16(email);
		owned_addresses.push_back(std::move(addr));
	}

	const auto card_span =
		card_count > 0
			? UNSAFE_BUFFERS(base::span<const ri_import_autofill_card>(cards, card_count))
			: base::span<const ri_import_autofill_card>();
	for (const auto &src : card_span) {
		if (src.struct_size < sizeof(ri_import_autofill_card)) {
			++pre_failed;
			continue;
		}
		std::string name, number, nickname;
		if (!OptionalUTF8(src.name_on_card, &name) || !OptionalUTF8(src.card_number, &number) ||
			!OptionalUTF8(src.nickname, &nickname)) {
			++pre_failed;
			continue;
		}
		const std::string digits = ExtractCardDigits(number);
		if (digits.size() < 12 || digits.size() > 19 || src.expiration_month < 0 ||
			src.expiration_month > 12 || (src.expiration_year != 0 && src.expiration_year < 2000)) {
			++pre_failed;
			continue;
		}
		OwnedAutofillCard card;
		card.name_on_card = base::UTF8ToUTF16(name);
		card.card_number_digits = base::UTF8ToUTF16(digits);
		card.expiration_month = src.expiration_month;
		card.expiration_year = src.expiration_year;
		card.nickname = base::UTF8ToUTF16(nickname);
		owned_cards.push_back(std::move(card));
	}

	const uint64_t token = tracker->RegisterPending(request_id, callback, context);
	if (owned_addresses.empty() && owned_cards.empty()) {
		tracker->PostCompletion(token, RI_OK, 0, 0, pre_failed);
		return RI_OK;
	}

	const uint64_t op_id = tracker->AllocateOperationId();
	auto op = std::make_unique<AutofillImportOperation>(tracker->GetWeakPtr(), op_id, token, pdm,
														std::move(owned_addresses),
														std::move(owned_cards), pre_failed);
	auto *raw_op = op.get();
	tracker->StoreOperation(op_id, std::move(op));
	raw_op->Start();
	return RI_OK;
}

} // namespace riarc::sdk
