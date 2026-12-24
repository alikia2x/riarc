#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/global_features.h"
#include "chrome/browser/ui/autofill/autofill_bubble_base.h"
#include "chrome/browser/ui/autofill/autofill_bubble_handler.h"
#include "chrome/browser/ui/autofill/payments/save_card_bubble_controller.h"
#include "chrome/browser/ui/autofill/payments/save_card_ui.h"
#include "chrome/browser/ui/autofill/save_address_bubble_controller.h"
#include "chrome/browser/ui/autofill/update_address_bubble_controller.h"
#include "chrome/browser/ui/passwords/passwords_model_delegate.h"
#include "components/application_locale_storage/application_locale_storage.h"
#include "components/autofill/core/browser/data_model/addresses/autofill_profile.h"
#include "components/autofill/core/browser/data_model/payments/credit_card.h"
#include "components/autofill/core/browser/field_types.h"
#include "components/autofill/core/browser/foundations/autofill_client.h"
#include "components/autofill/core/browser/ui/addresses/autofill_address_util.h"
#include "components/autofill/core/browser/ui/payments/payments_ui_closed_reasons.h"
#include "components/password_manager/core/browser/password_form.h"
#include "components/password_manager/core/common/password_manager_ui.h"
#include "components/signin/public/base/signin_buildflags.h"
#include "content/public/browser/web_contents.h"
#include "riarc/sdk/chromium/ri_browser_host.h"
#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"
#include "ui/base/unowned_user_data/scoped_unowned_user_data.h"
#include "url/gurl.h"
#include "url/origin.h"
#include <algorithm>
#include <limits>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace riarc::sdk {
namespace {

struct PendingPasswordPrompt {
	uint64_t request_id = 0;
	ri_handle profile_id = 0;
	ri_handle tab_id = 0;
	raw_ptr<content::WebContents> web_contents = nullptr;
	ri_password_prompt_kind kind = RI_PASSWORD_PROMPT_SAVE;
	std::string url;
	base::WeakPtr<PasswordsModelDelegate> delegate;
};

std::map<uint64_t, PendingPasswordPrompt> &PendingPasswordPrompts() {
	static base::NoDestructor<std::map<uint64_t, PendingPasswordPrompt>> prompts;
	return *prompts;
}

void EmitPasswordPromptCancelled(const PendingPasswordPrompt &prompt) {
	PendingEvent event{RI_PASSWORD_PROMPT_CANCELLED,
					   prompt.profile_id,
					   prompt.tab_id,
					   0,
					   prompt.request_id,
					   RI_CANCELLED,
					   {},
					   prompt.url};
	Engine::Get().Emit(std::move(event));
}

void CancelPasswordPromptsMatching(auto predicate, bool notify_bubble_hidden) {
	std::vector<PendingPasswordPrompt> cancelled;
	auto &prompts = PendingPasswordPrompts();
	for (auto it = prompts.begin(); it != prompts.end();) {
		if (predicate(it->second)) {
			cancelled.push_back(std::move(it->second));
			it = prompts.erase(it);
		} else {
			++it;
		}
	}
	for (auto &prompt : cancelled) {
		EmitPasswordPromptCancelled(prompt);
		if (notify_bubble_hidden && prompt.delegate) {
			prompt.delegate->OnBubbleHidden();
		}
	}
}

std::string AppLocale() {
	if (g_browser_process && g_browser_process->GetFeatures() &&
		g_browser_process->GetFeatures()->application_locale_storage()) {
		return g_browser_process->GetFeatures()->application_locale_storage()->Get();
	}
	return "en-US";
}

void PopulateAddressFields(const autofill::AutofillProfile &profile, const std::string &locale,
						   OwnedAutofillPromptData *data) {
	data->full_name = base::UTF16ToUTF8(profile.GetInfo(autofill::NAME_FULL, locale));
	data->street_address =
		base::UTF16ToUTF8(profile.GetInfo(autofill::ADDRESS_HOME_STREET_ADDRESS, locale));
	data->city = base::UTF16ToUTF8(profile.GetInfo(autofill::ADDRESS_HOME_CITY, locale));
	data->state = base::UTF16ToUTF8(profile.GetInfo(autofill::ADDRESS_HOME_STATE, locale));
	data->postal_code = base::UTF16ToUTF8(profile.GetInfo(autofill::ADDRESS_HOME_ZIP, locale));
	data->country_code = base::UTF16ToUTF8(profile.GetRawInfo(autofill::ADDRESS_HOME_COUNTRY));
	data->phone_number =
		base::UTF16ToUTF8(profile.GetInfo(autofill::PHONE_HOME_WHOLE_NUMBER, locale));
	data->email_address = base::UTF16ToUTF8(profile.GetInfo(autofill::EMAIL_ADDRESS, locale));
}

uint32_t CountUTF16CodePoints(std::u16string_view text) {
	size_t count = 0;
	for (size_t i = 0; i < text.size(); ++i) {
		const char16_t ch = text[i];
		if (ch >= 0xD800 && ch <= 0xDBFF && i + 1 < text.size() && text[i + 1] >= 0xDC00 &&
			text[i + 1] <= 0xDFFF) {
			++i;
		}
		++count;
	}
	return static_cast<uint32_t>(std::min<size_t>(count, std::numeric_limits<uint32_t>::max()));
}

class SdkAutofillBubble;

std::map<uint64_t, std::unique_ptr<SdkAutofillBubble>> &ActiveAutofillBubbles();
void ScheduleDeleteBubble(std::unique_ptr<SdkAutofillBubble> bubble);
void RetireAutofillBubbleById(uint64_t request_id);

class SdkAutofillBubble final : public autofill::AutofillBubbleBase {
public:
	static SdkAutofillBubble *
	CreateSaveAddress(uint64_t request_id, ri_handle profile_id, ri_handle tab_id,
					  content::WebContents *web_contents, std::string url,
					  std::unique_ptr<autofill::SaveAddressBubbleController> controller) {
		auto bubble = std::unique_ptr<SdkAutofillBubble>(
			new SdkAutofillBubble(request_id, profile_id, tab_id, web_contents,
								  RI_AUTOFILL_PROMPT_SAVE_ADDRESS, std::move(url)));
		bubble->save_address_controller_ = std::move(controller);
		return Register(std::move(bubble));
	}

	static SdkAutofillBubble *
	CreateUpdateAddress(uint64_t request_id, ri_handle profile_id, ri_handle tab_id,
						content::WebContents *web_contents, std::string url,
						std::unique_ptr<autofill::UpdateAddressBubbleController> controller) {
		auto bubble = std::unique_ptr<SdkAutofillBubble>(
			new SdkAutofillBubble(request_id, profile_id, tab_id, web_contents,
								  RI_AUTOFILL_PROMPT_UPDATE_ADDRESS, std::move(url)));
		bubble->update_address_controller_ = std::move(controller);
		return Register(std::move(bubble));
	}

	static SdkAutofillBubble *
	CreateSaveCard(uint64_t request_id, ri_handle profile_id, ri_handle tab_id,
				   content::WebContents *web_contents, std::string url,
				   ri_autofill_prompt_kind kind, autofill::SaveCardBubbleController *controller,
				   base::OnceCallback<void(autofill::PaymentsUiClosedReason)> closed_callback) {
		auto bubble = std::unique_ptr<SdkAutofillBubble>(new SdkAutofillBubble(
			request_id, profile_id, tab_id, web_contents, kind, std::move(url)));
		bubble->save_card_controller_ = controller;
		bubble->save_card_closed_callback_ = std::move(closed_callback);
		return Register(std::move(bubble));
	}

	~SdkAutofillBubble() override = default;

	uint64_t request_id() const { return request_id_; }
	ri_handle profile_id() const { return profile_id_; }
	ri_handle tab_id() const { return tab_id_; }
	content::WebContents *web_contents() const { return web_contents_; }
	const std::string &url() const { return url_; }
	bool is_emitted() const { return emitted_; }
	void set_emitted(bool emitted) { emitted_ = emitted; }

	// autofill::AutofillBubbleBase:
	void Hide() override {
		if (closing_)
			return;
		closing_ = true;
		// Clear non-owning card controller pointer and weak closed callback so
		// teardown cannot invoke a half-destroyed controller.
		save_card_controller_ = nullptr;
		save_card_closed_callback_.Reset();
		if (emitted_) {
			emitted_ = false;
			PendingEvent event{RI_AUTOFILL_PROMPT_CANCELLED,
							   profile_id_,
							   tab_id_,
							   0,
							   request_id_,
							   RI_CANCELLED,
							   {},
							   url_};
			Engine::Get().Emit(std::move(event));
		}
		RetireAutofillBubbleById(request_id_);
	}

	bool IsMouseHovered() const override { return false; }

	void Resolve(ri_autofill_prompt_decision decision) {
		if (closing_)
			return;
		closing_ = true;
		emitted_ = false;
		if (save_address_controller_) {
			auto controller = std::move(save_address_controller_);
			switch (decision) {
			case RI_AUTOFILL_PROMPT_ACCEPT:
				controller->OnUserDecision(
					autofill::AutofillClient::AddressPromptUserDecision::kAccepted,
					controller->GetAutofillProfile());
				break;
			case RI_AUTOFILL_PROMPT_DECLINE:
				controller->OnUserDecision(controller->GetCancelCallbackValue(), std::nullopt);
				break;
			case RI_AUTOFILL_PROMPT_DISMISS:
				controller->OnUserDecision(
					autofill::AutofillClient::AddressPromptUserDecision::kIgnored, std::nullopt);
				break;
			}
			controller->OnBubbleClosed();
		} else if (update_address_controller_) {
			auto controller = std::move(update_address_controller_);
			switch (decision) {
			case RI_AUTOFILL_PROMPT_ACCEPT:
				controller->OnUserDecision(
					autofill::AutofillClient::AddressPromptUserDecision::kAccepted,
					controller->GetProfileToSave());
				break;
			case RI_AUTOFILL_PROMPT_DECLINE:
				controller->OnUserDecision(
					autofill::AutofillClient::AddressPromptUserDecision::kDeclined, std::nullopt);
				break;
			case RI_AUTOFILL_PROMPT_DISMISS:
				controller->OnUserDecision(
					autofill::AutofillClient::AddressPromptUserDecision::kIgnored, std::nullopt);
				break;
			}
			controller->OnBubbleClosed();
		} else if (save_card_controller_ || save_card_closed_callback_) {
			autofill::SaveCardBubbleController *controller = save_card_controller_;
			save_card_controller_ = nullptr;
			auto on_closed = std::move(save_card_closed_callback_);
			switch (decision) {
			case RI_AUTOFILL_PROMPT_ACCEPT:
				if (controller)
					controller->OnSaveButton({});
				if (on_closed)
					std::move(on_closed).Run(autofill::PaymentsUiClosedReason::kAccepted);
				break;
			case RI_AUTOFILL_PROMPT_DECLINE:
				if (on_closed)
					std::move(on_closed).Run(autofill::PaymentsUiClosedReason::kCancelled);
				break;
			case RI_AUTOFILL_PROMPT_DISMISS:
				if (on_closed)
					std::move(on_closed).Run(autofill::PaymentsUiClosedReason::kClosed);
				break;
			}
		}
	}

	void CancelByHost() {
		if (closing_)
			return;
		if (emitted_) {
			emitted_ = false;
			PendingEvent event{RI_AUTOFILL_PROMPT_CANCELLED,
							   profile_id_,
							   tab_id_,
							   0,
							   request_id_,
							   RI_CANCELLED,
							   {},
							   url_};
			Engine::Get().Emit(std::move(event));
		}
		Resolve(RI_AUTOFILL_PROMPT_DISMISS);
	}

private:
	SdkAutofillBubble(uint64_t request_id, ri_handle profile_id, ri_handle tab_id,
					  content::WebContents *web_contents, ri_autofill_prompt_kind /*kind*/,
					  std::string url)
		: request_id_(request_id), profile_id_(profile_id), tab_id_(tab_id),
		  web_contents_(web_contents), url_(std::move(url)) {}

	static SdkAutofillBubble *Register(std::unique_ptr<SdkAutofillBubble> bubble) {
		const uint64_t id = bubble->request_id();
		SdkAutofillBubble *raw = bubble.get();
		ActiveAutofillBubbles().emplace(id, std::move(bubble));
		return raw;
	}

	uint64_t request_id_ = 0;
	ri_handle profile_id_ = 0;
	ri_handle tab_id_ = 0;
	raw_ptr<content::WebContents> web_contents_ = nullptr;
	std::string url_;
	bool emitted_ = false;
	bool closing_ = false;
	std::unique_ptr<autofill::SaveAddressBubbleController> save_address_controller_;
	std::unique_ptr<autofill::UpdateAddressBubbleController> update_address_controller_;
	raw_ptr<autofill::SaveCardBubbleController> save_card_controller_ = nullptr;
	base::OnceCallback<void(autofill::PaymentsUiClosedReason)> save_card_closed_callback_;
};

std::map<uint64_t, std::unique_ptr<SdkAutofillBubble>> &ActiveAutofillBubbles() {
	static base::NoDestructor<std::map<uint64_t, std::unique_ptr<SdkAutofillBubble>>> bubbles;
	return *bubbles;
}

void ScheduleDeleteBubble(std::unique_ptr<SdkAutofillBubble> bubble) {
	if (!bubble)
		return;
	base::SingleThreadTaskRunner::GetCurrentDefault()->DeleteSoon(FROM_HERE, bubble.release());
}

void RetireAutofillBubbleById(uint64_t request_id) {
	auto &bubbles = ActiveAutofillBubbles();
	auto it = bubbles.find(request_id);
	if (it == bubbles.end())
		return;
	std::unique_ptr<SdkAutofillBubble> bubble = std::move(it->second);
	bubbles.erase(it);
	ScheduleDeleteBubble(std::move(bubble));
}

void CancelAutofillBubblesMatching(auto predicate) {
	std::vector<std::unique_ptr<SdkAutofillBubble>> cancelled;
	auto &bubbles = ActiveAutofillBubbles();
	for (auto it = bubbles.begin(); it != bubbles.end();) {
		if (predicate(*it->second)) {
			cancelled.push_back(std::move(it->second));
			it = bubbles.erase(it);
		} else {
			++it;
		}
	}
	for (auto &bubble : cancelled) {
		bubble->CancelByHost();
		ScheduleDeleteBubble(std::move(bubble));
	}
}

void ScheduleAutoDismiss(uint64_t request_id) {
	base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
		FROM_HERE, base::BindOnce(
					   [](uint64_t id) {
						   auto &bubbles = ActiveAutofillBubbles();
						   auto it = bubbles.find(id);
						   if (it == bubbles.end())
							   return;
						   std::unique_ptr<SdkAutofillBubble> bubble = std::move(it->second);
						   bubbles.erase(it);
						   bubble->Resolve(RI_AUTOFILL_PROMPT_DISMISS);
						   ScheduleDeleteBubble(std::move(bubble));
					   },
					   request_id));
}

} // namespace

class SdkAutofillBubbleHandler final : public autofill::AutofillBubbleHandler {
public:
	explicit SdkAutofillBubbleHandler(ui::UnownedUserDataHost &unowned_user_data_host)
		: scoped_user_data_(unowned_user_data_host, *this) {}

	SdkAutofillBubbleHandler(const SdkAutofillBubbleHandler &) = delete;
	SdkAutofillBubbleHandler &operator=(const SdkAutofillBubbleHandler &) = delete;
	~SdkAutofillBubbleHandler() override = default;

	autofill::AutofillBubbleBase *
	ShowSaveCreditCardBubble(content::WebContents *web_contents,
							 autofill::SaveCardBubbleController *controller,
							 bool /*is_user_gesture*/) override {
		if (!controller)
			return nullptr;
		auto &engine = Engine::Get();
		Tab *tab = engine.FindTabByContents(web_contents);
		const autofill::PaymentsBubbleType bubble_type = controller->GetPaymentsBubbleType();
		ri_autofill_prompt_kind kind = RI_AUTOFILL_PROMPT_SAVE_CARD;
		switch (bubble_type) {
		case autofill::PaymentsBubbleType::kLocalSave:
		case autofill::PaymentsBubbleType::kUploadSave:
			kind = RI_AUTOFILL_PROMPT_SAVE_CARD;
			break;
		case autofill::PaymentsBubbleType::kLocalCvcSave:
		case autofill::PaymentsBubbleType::kUploadCvcSave:
			kind = RI_AUTOFILL_PROMPT_SAVE_CVC;
			break;
		case autofill::PaymentsBubbleType::kUploadInProgress:
		case autofill::PaymentsBubbleType::kManageCards:
		case autofill::PaymentsBubbleType::kUploadComplete:
		case autofill::PaymentsBubbleType::kUploadCardholderNameUpdate:
		case autofill::PaymentsBubbleType::kInactive:
			// Informational / non-prompt bubbles are auto-dismissed headlessly.
			break;
		}
		const uint64_t request_id = engine.Next();
		const std::string url = web_contents ? web_contents->GetVisibleURL().spec() : std::string();
		const bool is_prompt = bubble_type == autofill::PaymentsBubbleType::kLocalSave ||
							   bubble_type == autofill::PaymentsBubbleType::kUploadSave ||
							   bubble_type == autofill::PaymentsBubbleType::kLocalCvcSave ||
							   bubble_type == autofill::PaymentsBubbleType::kUploadCvcSave;
		const bool should_present = tab && engine.callback && is_prompt;
		// Never retain a non-owning SaveCardBubbleController pointer on auto-dismissed
		// or tabless bubbles; rely on Chromium's weak-ptr-bound closed callback instead.
		SdkAutofillBubble *bubble = SdkAutofillBubble::CreateSaveCard(
			request_id, tab ? tab->profile() : 0, tab ? tab->id() : 0, web_contents, url, kind,
			should_present ? controller : nullptr, controller->GetOnBubbleClosedCallback());
		if (!should_present) {
			ScheduleAutoDismiss(request_id);
			return bubble;
		}

		const autofill::CreditCard &card = controller->GetCard();
		const std::string locale = AppLocale();
		OwnedAutofillPromptData data;
		data.kind = kind;
		data.title = base::UTF16ToUTF8(controller->GetWindowTitle());
		data.detail = base::UTF16ToUTF8(controller->GetExplanatoryMessage());
		data.accept_label = base::UTF16ToUTF8(controller->GetAcceptButtonText());
		data.decline_label = base::UTF16ToUTF8(controller->GetDeclineButtonText());
		data.summary = base::UTF16ToUTF8(card.CardNameAndLastFourDigits());
		data.card_holder_name =
			base::UTF16ToUTF8(card.GetInfo(autofill::CREDIT_CARD_NAME_FULL, locale));
		data.card_last_four = base::UTF16ToUTF8(card.LastFourDigits());
		data.card_network = base::UTF16ToUTF8(card.NetworkForDisplay());
		data.card_exp_month = static_cast<int32_t>(card.expiration_month());
		data.card_exp_year = static_cast<int32_t>(card.expiration_year());
		data.is_upload_save = controller->IsUploadSave();

		bubble->set_emitted(true);
		PendingEvent event{
			RI_AUTOFILL_PROMPT_REQUESTED, tab->profile(), tab->id(), 0, request_id, RI_OK, {}, url};
		event.autofill_prompt = std::move(data);
		engine.Emit(std::move(event));
		return bubble;
	}

	autofill::AutofillBubbleBase *ShowIbanBubble(content::WebContents *,
												 autofill::IbanBubbleController *, bool,
												 autofill::IbanBubbleType) override {
		return nullptr;
	}

	autofill::AutofillBubbleBase *
	ShowOfferNotificationBubble(content::WebContents *,
								autofill::OfferNotificationBubbleController *, bool) override {
		return nullptr;
	}

	autofill::AutofillBubbleBase *
	ShowSaveAutofillAiDataBubble(content::WebContents *,
								 autofill::AutofillAiImportDataController *) override {
		return nullptr;
	}

	autofill::AutofillBubbleBase *
	ShowAutofillAiLocalSaveNotification(content::WebContents *,
										autofill::AutofillAiImportDataController *) override {
		return nullptr;
	}

	autofill::AutofillBubbleBase *
	ShowSaveAddressProfileBubble(content::WebContents *web_contents,
								 std::unique_ptr<autofill::SaveAddressBubbleController> controller,
								 bool /*is_user_gesture*/) override {
		if (!controller)
			return nullptr;
		auto &engine = Engine::Get();
		Tab *tab = engine.FindTabByContents(web_contents);
		const uint64_t request_id = engine.Next();
		const std::string url = web_contents ? web_contents->GetVisibleURL().spec() : std::string();
		autofill::SaveAddressBubbleController *raw_controller = controller.get();
		SdkAutofillBubble *bubble = SdkAutofillBubble::CreateSaveAddress(
			request_id, tab ? tab->profile() : 0, tab ? tab->id() : 0, web_contents, url,
			std::move(controller));
		if (!tab || !engine.callback) {
			ScheduleAutoDismiss(request_id);
			return bubble;
		}

		OwnedAutofillPromptData data;
		data.kind = RI_AUTOFILL_PROMPT_SAVE_ADDRESS;
		data.title = base::UTF16ToUTF8(raw_controller->GetWindowTitle());
		data.summary = base::UTF16ToUTF8(raw_controller->GetAddressSummary());
		data.detail = base::UTF16ToUTF8(raw_controller->GetBodyText());
		data.accept_label = base::UTF16ToUTF8(raw_controller->GetOkButtonLabel());
		data.decline_label = base::UTF16ToUTF8(raw_controller->GetNegativeButtonLabel());
		PopulateAddressFields(raw_controller->GetAutofillProfile(), AppLocale(), &data);

		bubble->set_emitted(true);
		PendingEvent event{
			RI_AUTOFILL_PROMPT_REQUESTED, tab->profile(), tab->id(), 0, request_id, RI_OK, {}, url};
		event.autofill_prompt = std::move(data);
		engine.Emit(std::move(event));
		return bubble;
	}

#if BUILDFLAG(ENABLE_DICE_SUPPORT)
	autofill::AutofillBubbleBase *
	ShowAddressSignInPromo(content::WebContents *, const autofill::AutofillProfile &) override {
		return nullptr;
	}
#endif // BUILDFLAG(ENABLE_DICE_SUPPORT)

	autofill::AutofillBubbleBase *ShowUpdateAddressProfileBubble(
		content::WebContents *web_contents,
		std::unique_ptr<autofill::UpdateAddressBubbleController> controller,
		bool /*is_user_gesture*/) override {
		if (!controller)
			return nullptr;
		auto &engine = Engine::Get();
		Tab *tab = engine.FindTabByContents(web_contents);
		const uint64_t request_id = engine.Next();
		const std::string url = web_contents ? web_contents->GetVisibleURL().spec() : std::string();
		autofill::UpdateAddressBubbleController *raw_controller = controller.get();
		SdkAutofillBubble *bubble = SdkAutofillBubble::CreateUpdateAddress(
			request_id, tab ? tab->profile() : 0, tab ? tab->id() : 0, web_contents, url,
			std::move(controller));
		if (!tab || !engine.callback) {
			ScheduleAutoDismiss(request_id);
			return bubble;
		}

		const std::string locale = AppLocale();
		const auto diff = autofill::GetProfileDifferenceForUi(
			raw_controller->GetProfileToSave(), raw_controller->GetOriginalProfile(), locale);
		const bool has_empty_original_values =
			std::ranges::none_of(diff, [](const autofill::ProfileValueDifference &entry) {
				return !entry.second_value.empty();
			});

		OwnedAutofillPromptData data;
		data.kind = RI_AUTOFILL_PROMPT_UPDATE_ADDRESS;
		data.title = base::UTF16ToUTF8(raw_controller->GetWindowTitle(has_empty_original_values));
		data.summary = base::UTF16ToUTF8(autofill::GetEnvelopeStyleAddress(
			raw_controller->GetProfileToSave(), locale, /*include_recipient=*/true,
			/*include_country=*/true));
		data.detail = base::UTF16ToUTF8(raw_controller->GetFooterMessage());
		data.accept_label =
			base::UTF16ToUTF8(raw_controller->GetPositiveButtonText(has_empty_original_values));
		data.decline_label =
			base::UTF16ToUTF8(raw_controller->GetNegativeButtonText(has_empty_original_values));
		PopulateAddressFields(raw_controller->GetProfileToSave(), locale, &data);

		bubble->set_emitted(true);
		PendingEvent event{
			RI_AUTOFILL_PROMPT_REQUESTED, tab->profile(), tab->id(), 0, request_id, RI_OK, {}, url};
		event.autofill_prompt = std::move(data);
		engine.Emit(std::move(event));
		return bubble;
	}

	autofill::AutofillBubbleBase *ShowFilledCardInformationBubble(
		content::WebContents *, autofill::FilledCardInformationBubbleController *, bool) override {
		return nullptr;
	}

	autofill::AutofillBubbleBase *
	ShowVirtualCardEnrollBubble(content::WebContents *,
								autofill::VirtualCardEnrollBubbleController *, bool) override {
		return nullptr;
	}

	autofill::AutofillBubbleBase *ShowVirtualCardEnrollConfirmationBubble(
		content::WebContents *, autofill::VirtualCardEnrollBubbleController *) override {
		return nullptr;
	}

	autofill::AutofillBubbleBase *
	ShowMandatoryReauthBubble(content::WebContents *, autofill::MandatoryReauthBubbleController *,
							  bool, autofill::MandatoryReauthBubbleType) override {
		return nullptr;
	}

	autofill::AutofillBubbleBase *
	ShowSaveCardConfirmationBubble(content::WebContents *,
								   autofill::SaveCardBubbleController *) override {
		return nullptr;
	}

	autofill::AutofillBubbleBase *
	ShowSaveIbanConfirmationBubble(content::WebContents *,
								   autofill::IbanBubbleController *) override {
		return nullptr;
	}

	autofill::AutofillBubbleBase *
	ShowOmniboxAutofillBubble(content::WebContents *,
							  autofill::OmniboxAutofillBubbleController *) override {
		return nullptr;
	}

	autofill::AutofillBubbleBase *ShowPaymentsChurnedUsersBubble(
		content::WebContents *, autofill::PaymentsChurnedUsersBubbleController *, bool) override {
		return nullptr;
	}

	autofill::AutofillBubbleBase *ShowPaymentsChurnedUsersConfirmationBubble(
		content::WebContents *, autofill::PaymentsChurnedUsersBubbleController *) override {
		return nullptr;
	}

	autofill::AutofillBubbleBase *ShowWalletReminderNoticeBubble(
		content::WebContents *, autofill::WalletReminderNoticeBubbleController *, bool) override {
		return nullptr;
	}

private:
	ui::ScopedUnownedUserData<autofill::AutofillBubbleHandler> scoped_user_data_;
};

void SdkAutofillBubbleHandlerDeleter::operator()(SdkAutofillBubbleHandler *ptr) const {
	delete ptr;
}

std::unique_ptr<SdkAutofillBubbleHandler, SdkAutofillBubbleHandlerDeleter>
CreateSdkAutofillBubbleHandler(ui::UnownedUserDataHost &unowned_user_data_host) {
	return std::unique_ptr<SdkAutofillBubbleHandler, SdkAutofillBubbleHandlerDeleter>(
		new SdkAutofillBubbleHandler(unowned_user_data_host));
}

autofill::AutofillBubbleHandler *GetSdkAutofillBubbleHandlerPtr(SdkAutofillBubbleHandler *handler) {
	return handler;
}

bool HasPendingPasswordPrompt(uint64_t request_id) {
	auto it = PendingPasswordPrompts().find(request_id);
	return it != PendingPasswordPrompts().end() && it->second.delegate;
}

bool HasPendingAutofillPrompt(uint64_t request_id) {
	return ActiveAutofillBubbles().contains(request_id);
}

void CancelPendingPasswordPromptsForTab(ri_handle tab_id) {
	CancelPasswordPromptsMatching(
		[tab_id](const PendingPasswordPrompt &p) { return p.tab_id == tab_id; },
		/*notify_bubble_hidden=*/true);
}

void CancelPendingPasswordPromptsForProfile(ri_handle profile_id) {
	CancelPasswordPromptsMatching(
		[profile_id](const PendingPasswordPrompt &p) { return p.profile_id == profile_id; },
		/*notify_bubble_hidden=*/true);
}

void CancelAllPendingPasswordPrompts() {
	CancelPasswordPromptsMatching([](const PendingPasswordPrompt &) { return true; },
								  /*notify_bubble_hidden=*/true);
}

void CancelPendingAutofillPromptsForTab(ri_handle tab_id) {
	CancelAutofillBubblesMatching(
		[tab_id](const SdkAutofillBubble &b) { return b.tab_id() == tab_id; });
}

void CancelPendingAutofillPromptsForProfile(ri_handle profile_id) {
	CancelAutofillBubblesMatching(
		[profile_id](const SdkAutofillBubble &b) { return b.profile_id() == profile_id; });
}

void CancelAllPendingAutofillPrompts() {
	CancelAutofillBubblesMatching([](const SdkAutofillBubble &) { return true; });
}

ri_status TabRespondPasswordPrompt(uint64_t request_id, ri_password_prompt_decision decision,
								   const char *edited_username) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto &prompts = PendingPasswordPrompts();
	auto it = prompts.find(request_id);
	if (it == prompts.end())
		return RI_INVALID_HANDLE;
	if (decision != RI_PASSWORD_PROMPT_DISMISS && decision != RI_PASSWORD_PROMPT_SAVE_OR_UPDATE &&
		decision != RI_PASSWORD_PROMPT_NEVER) {
		return RI_INVALID_ARGUMENT;
	}
	if (decision == RI_PASSWORD_PROMPT_NEVER && it->second.kind != RI_PASSWORD_PROMPT_SAVE) {
		return RI_INVALID_ARGUMENT;
	}
	PendingPasswordPrompt prompt = std::move(it->second);
	prompts.erase(it);
	if (!prompt.delegate)
		return RI_INVALID_HANDLE;
	const password_manager::ui::State state = prompt.delegate->GetState();
	const bool is_save_or_update = state == password_manager::ui::PENDING_PASSWORD_STATE ||
								   state == password_manager::ui::PENDING_PASSWORD_UPDATE_STATE;
	if (!is_save_or_update) {
		prompt.delegate->OnBubbleHidden();
		return RI_CANCELLED;
	}
	switch (decision) {
	case RI_PASSWORD_PROMPT_SAVE_OR_UPDATE: {
		const password_manager::PasswordForm &pending = prompt.delegate->GetPendingPassword();
		const std::u16string username =
			edited_username ? base::UTF8ToUTF16(edited_username) : pending.username_value;
		prompt.delegate->SavePassword(username, pending.password_value);
		if (prompt.delegate)
			prompt.delegate->OnBubbleHidden();
		break;
	}
	case RI_PASSWORD_PROMPT_NEVER:
		if (state != password_manager::ui::PENDING_PASSWORD_STATE) {
			if (prompt.delegate)
				prompt.delegate->OnBubbleHidden();
			return RI_CANCELLED;
		}
		prompt.delegate->NeverSavePassword();
		if (prompt.delegate)
			prompt.delegate->OnBubbleHidden();
		break;
	case RI_PASSWORD_PROMPT_DISMISS:
		prompt.delegate->OnNoInteraction();
		if (prompt.delegate)
			prompt.delegate->OnBubbleHidden();
		break;
	}
	return RI_OK;
}

ri_status TabRespondAutofillPrompt(uint64_t request_id, ri_autofill_prompt_decision decision) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (decision != RI_AUTOFILL_PROMPT_DISMISS && decision != RI_AUTOFILL_PROMPT_ACCEPT &&
		decision != RI_AUTOFILL_PROMPT_DECLINE) {
		return RI_INVALID_ARGUMENT;
	}
	auto &bubbles = ActiveAutofillBubbles();
	auto it = bubbles.find(request_id);
	if (it == bubbles.end())
		return RI_INVALID_HANDLE;
	std::unique_ptr<SdkAutofillBubble> bubble = std::move(it->second);
	bubbles.erase(it);
	bubble->Resolve(decision);
	ScheduleDeleteBubble(std::move(bubble));
	return RI_OK;
}

} // namespace riarc::sdk

namespace riarc {

bool ShowSDKPasswordPrompt(content::WebContents *web_contents,
						   base::WeakPtr<PasswordsModelDelegate> delegate, bool /*user_action*/) {
	if (!web_contents || !delegate)
		return false;
	auto &engine = sdk::Engine::Get();
	sdk::Tab *tab = engine.FindTabByContents(web_contents);
	if (!tab || !engine.callback)
		return false;
	const password_manager::ui::State state = delegate->GetState();
	ri_password_prompt_kind kind = RI_PASSWORD_PROMPT_SAVE;
	bool can_never_save = false;
	if (state == password_manager::ui::PENDING_PASSWORD_STATE) {
		kind = RI_PASSWORD_PROMPT_SAVE;
		can_never_save = true;
	} else if (state == password_manager::ui::PENDING_PASSWORD_UPDATE_STATE) {
		kind = RI_PASSWORD_PROMPT_UPDATE;
		can_never_save = false;
	} else {
		return false;
	}

	// Replace any stale prompt on this WebContents without invoking
	// OnBubbleHidden() on the delegate that is opening this replacement prompt.
	sdk::CancelPasswordPromptsMatching(
		[web_contents](const sdk::PendingPasswordPrompt &p) {
			return p.web_contents == web_contents;
		},
		/*notify_bubble_hidden=*/false);

	const password_manager::PasswordForm &pending = delegate->GetPendingPassword();
	const uint64_t request_id = engine.Next();
	const std::string origin = delegate->GetOrigin().Serialize();
	const std::string page_url = web_contents->GetVisibleURL().spec();

	sdk::PendingPasswordPrompt prompt;
	prompt.request_id = request_id;
	prompt.profile_id = tab->profile();
	prompt.tab_id = tab->id();
	prompt.web_contents = web_contents;
	prompt.kind = kind;
	prompt.url = page_url;
	prompt.delegate = delegate;
	sdk::PendingPasswordPrompts().emplace(request_id, std::move(prompt));

	delegate->OnBubbleShown();

	sdk::OwnedPasswordPromptData data;
	data.kind = kind;
	data.origin = origin;
	data.username = base::UTF16ToUTF8(pending.username_value);
	data.password_length = sdk::CountUTF16CodePoints(pending.password_value.value());
	data.can_never_save = can_never_save;

	sdk::PendingEvent event{RI_PASSWORD_PROMPT_REQUESTED,
							tab->profile(),
							tab->id(),
							0,
							request_id,
							RI_OK,
							{},
							page_url};
	event.password_prompt = std::move(data);
	engine.Emit(std::move(event));
	return true;
}

void HideSDKPasswordPrompt(content::WebContents *web_contents) {
	if (!web_contents)
		return;
	sdk::CancelPasswordPromptsMatching(
		[web_contents](const sdk::PendingPasswordPrompt &p) {
			return p.web_contents == web_contents;
		},
		/*notify_bubble_hidden=*/false);
}

} // namespace riarc
