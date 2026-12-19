#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "base/functional/callback.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/utf_string_conversions.h"
#include "content/public/browser/javascript_dialog_manager.h"
#include "content/public/browser/login_delegate.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "net/base/auth.h"
#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"
#include "url/gurl.h"
#include "url/origin.h"
#include <algorithm>
#include <string>
#include <utility>
#include <vector>

namespace riarc::sdk {

class SdkLoginDelegate final : public content::LoginDelegate {
public:
	SdkLoginDelegate(uint64_t request_id, ri_handle profile_id, ri_handle tab_id, std::string url,
					 LoginAuthRequiredCallback callback)
		: request_id_(request_id), profile_id_(profile_id), tab_id_(tab_id), url_(std::move(url)),
		  callback_(std::move(callback)) {}

	~SdkLoginDelegate() override {
		weak_.InvalidateWeakPtrs();
		if (request_id_ != 0) {
			auto &engine = Engine::Get();
			engine.pending_auth_requests.erase(request_id_);
			if (callback_) {
				callback_.Reset();
				PendingEvent cancelled{RI_AUTH_CANCELLED, profile_id_,	tab_id_, 0,
									   request_id_,		  RI_CANCELLED, {},		 url_};
				engine.Emit(std::move(cancelled));
			}
			request_id_ = 0;
		}
	}

	ri_handle tab_id() const { return tab_id_; }
	base::WeakPtr<SdkLoginDelegate> GetWeakPtr() { return weak_.GetWeakPtr(); }

	void Resolve(bool accept, const std::string &username, const std::string &password) {
		const uint64_t req_id = request_id_;
		request_id_ = 0;
		Engine::Get().pending_auth_requests.erase(req_id);
		auto cb = std::move(callback_);
		if (!cb)
			return;
		if (accept) {
			std::move(cb).Run(
				net::AuthCredentials(base::UTF8ToUTF16(username), base::UTF8ToUTF16(password)));
		} else {
			std::move(cb).Run(std::nullopt);
		}
	}

	void CancelByHost() {
		const uint64_t req_id = request_id_;
		request_id_ = 0;
		if (req_id != 0) {
			Engine::Get().pending_auth_requests.erase(req_id);
		}
		auto cb = std::move(callback_);
		if (req_id != 0) {
			PendingEvent cancelled{RI_AUTH_CANCELLED, profile_id_, tab_id_, 0, req_id,
								   RI_CANCELLED,	  {},		   url_};
			Engine::Get().Emit(std::move(cancelled));
		}
		if (cb) {
			std::move(cb).Run(std::nullopt);
		}
	}

private:
	uint64_t request_id_ = 0;
	ri_handle profile_id_ = 0;
	ri_handle tab_id_ = 0;
	std::string url_;
	LoginAuthRequiredCallback callback_;
	base::WeakPtrFactory<SdkLoginDelegate> weak_{this};
};

class SdkJavaScriptDialogManager final : public content::JavaScriptDialogManager {
public:
	struct PendingDialog {
		uint64_t request_id = 0;
		ri_handle profile_id = 0;
		ri_handle tab_id = 0;
		raw_ptr<content::WebContents> web_contents = nullptr;
		ri_js_dialog_type type = RI_JS_DIALOG_ALERT;
		std::string url;
		DialogClosedCallback callback;
	};

	SdkJavaScriptDialogManager() = default;
	~SdkJavaScriptDialogManager() override {
		CancelAll(/*emit_cancelled=*/false, /*run_callbacks=*/false);
	}

	bool HasPending(uint64_t request_id) const { return pending_.contains(request_id); }

	void RunJavaScriptDialog(content::WebContents *web_contents,
							 content::RenderFrameHost *render_frame_host,
							 content::JavaScriptDialogType dialog_type,
							 const std::u16string &message_text,
							 const std::u16string &default_prompt_text,
							 DialogClosedCallback callback, bool *did_suppress_message) override {
		if (did_suppress_message)
			*did_suppress_message = false;
		auto &engine = Engine::Get();
		Tab *tab = engine.FindTabByContents(web_contents);
		if (!tab || !engine.callback) {
			if (did_suppress_message)
				*did_suppress_message = true;
			return;
		}
		ri_js_dialog_type mapped_type = RI_JS_DIALOG_ALERT;
		switch (dialog_type) {
		case content::JAVASCRIPT_DIALOG_TYPE_ALERT:
			mapped_type = RI_JS_DIALOG_ALERT;
			break;
		case content::JAVASCRIPT_DIALOG_TYPE_CONFIRM:
			mapped_type = RI_JS_DIALOG_CONFIRM;
			break;
		case content::JAVASCRIPT_DIALOG_TYPE_PROMPT:
			mapped_type = RI_JS_DIALOG_PROMPT;
			break;
		}
		const uint64_t request_id = engine.Next();
		const std::string url = render_frame_host ? render_frame_host->GetLastCommittedURL().spec()
												  : web_contents->GetVisibleURL().spec();
		PendingDialog dialog;
		dialog.request_id = request_id;
		dialog.profile_id = tab->profile();
		dialog.tab_id = tab->id();
		dialog.web_contents = web_contents;
		dialog.type = mapped_type;
		dialog.url = url;
		dialog.callback = std::move(callback);
		pending_.emplace(request_id, std::move(dialog));

		OwnedJsDialogData data;
		data.type = mapped_type;
		data.message = base::UTF16ToUTF8(message_text);
		data.default_prompt_text = base::UTF16ToUTF8(default_prompt_text);
		data.is_reload = false;
		PendingEvent event{
			RI_JS_DIALOG_REQUESTED, tab->profile(), tab->id(), 0, request_id, RI_OK, {}, url};
		event.js_dialog = std::move(data);
		engine.Emit(std::move(event));
	}

	void RunBeforeUnloadDialog(content::WebContents *web_contents,
							   content::RenderFrameHost *render_frame_host, bool is_reload,
							   DialogClosedCallback callback) override {
		auto &engine = Engine::Get();
		Tab *tab = engine.FindTabByContents(web_contents);
		if (!tab || !engine.callback) {
			std::move(callback).Run(/*success=*/true, std::u16string());
			return;
		}
		const uint64_t request_id = engine.Next();
		const std::string url = render_frame_host ? render_frame_host->GetLastCommittedURL().spec()
												  : web_contents->GetVisibleURL().spec();
		PendingDialog dialog;
		dialog.request_id = request_id;
		dialog.profile_id = tab->profile();
		dialog.tab_id = tab->id();
		dialog.web_contents = web_contents;
		dialog.type = RI_JS_DIALOG_BEFOREUNLOAD;
		dialog.url = url;
		dialog.callback = std::move(callback);
		pending_.emplace(request_id, std::move(dialog));

		OwnedJsDialogData data;
		data.type = RI_JS_DIALOG_BEFOREUNLOAD;
		data.is_reload = is_reload;
		PendingEvent event{
			RI_JS_DIALOG_REQUESTED, tab->profile(), tab->id(), 0, request_id, RI_OK, {}, url};
		event.js_dialog = std::move(data);
		engine.Emit(std::move(event));
	}

	bool HandleJavaScriptDialog(content::WebContents *web_contents, bool accept,
								const std::u16string *prompt_override) override {
		for (auto it = pending_.begin(); it != pending_.end(); ++it) {
			if (it->second.web_contents == web_contents) {
				PendingDialog dialog = std::move(it->second);
				pending_.erase(it);
				if (dialog.callback) {
					std::move(dialog.callback)
						.Run(accept, prompt_override ? *prompt_override : std::u16string());
				}
				return true;
			}
		}
		return false;
	}

	void CancelDialogs(content::WebContents *web_contents, bool /*reset_state*/) override {
		std::vector<PendingDialog> cancelled;
		for (auto it = pending_.begin(); it != pending_.end();) {
			if (it->second.web_contents == web_contents) {
				cancelled.push_back(std::move(it->second));
				it = pending_.erase(it);
			} else {
				++it;
			}
		}
		EmitAndDropCancelled(std::move(cancelled), /*emit_cancelled=*/true, /*run_callbacks=*/true);
	}

	void CancelAll(bool emit_cancelled, bool run_callbacks) {
		std::vector<PendingDialog> cancelled;
		for (auto &[_, dialog] : pending_) {
			cancelled.push_back(std::move(dialog));
		}
		pending_.clear();
		EmitAndDropCancelled(std::move(cancelled), emit_cancelled, run_callbacks);
	}

	ri_status Respond(uint64_t request_id, bool accept, const char *prompt_text) {
		auto it = pending_.find(request_id);
		if (it == pending_.end())
			return RI_INVALID_HANDLE;
		PendingDialog dialog = std::move(it->second);
		pending_.erase(it);
		if (dialog.callback) {
			const std::u16string text =
				prompt_text ? base::UTF8ToUTF16(prompt_text) : std::u16string();
			std::move(dialog.callback).Run(accept, text);
		}
		return RI_OK;
	}

private:
	static void EmitAndDropCancelled(std::vector<PendingDialog> cancelled, bool emit_cancelled,
									 bool run_callbacks) {
		auto &engine = Engine::Get();
		for (auto &dialog : cancelled) {
			if (emit_cancelled) {
				PendingEvent event{RI_JS_DIALOG_CANCELLED,
								   dialog.profile_id,
								   dialog.tab_id,
								   0,
								   dialog.request_id,
								   RI_CANCELLED,
								   {},
								   std::move(dialog.url)};
				engine.Emit(std::move(event));
			}
			if (run_callbacks && dialog.callback) {
				std::move(dialog.callback).Run(/*success=*/false, std::u16string());
			}
		}
	}

	std::map<uint64_t, PendingDialog> pending_;
};

void SdkJavaScriptDialogManagerDeleter::operator()(SdkJavaScriptDialogManager *ptr) const {
	delete ptr;
}

SdkJavaScriptDialogManager *Engine::js_dialog_manager() {
	if (!js_dialog_manager_) {
		js_dialog_manager_.reset(new SdkJavaScriptDialogManager());
	}
	return js_dialog_manager_.get();
}

bool Engine::HasPendingAuth(uint64_t request_id) const {
	auto it = pending_auth_requests.find(request_id);
	return it != pending_auth_requests.end() && it->second;
}

bool Engine::HasPendingJsDialog(uint64_t request_id) const {
	return js_dialog_manager_ && js_dialog_manager_->HasPending(request_id);
}

void Engine::CancelPendingAuthForTab(ri_handle tab_id) {
	std::vector<base::WeakPtr<SdkLoginDelegate>> to_cancel;
	for (auto it = pending_auth_requests.begin(); it != pending_auth_requests.end();) {
		if (!it->second) {
			it = pending_auth_requests.erase(it);
		} else if (tab_id == 0 || it->second->tab_id() == tab_id) {
			to_cancel.push_back(it->second);
			it = pending_auth_requests.erase(it);
		} else {
			++it;
		}
	}
	for (const auto &delegate : to_cancel) {
		if (delegate) {
			delegate->CancelByHost();
		}
	}
}

void Engine::CancelAllPendingAuth() {
	CancelPendingAuthForTab(0);
}

void CancelAllPendingJsDialogs() {
	if (auto &mgr = Engine::Get().js_dialog_manager_) {
		mgr->CancelAll(/*emit_cancelled=*/true, /*run_callbacks=*/true);
	}
}

void CancelJsDialogsForContents(content::WebContents *contents, bool reset_state) {
	if (!contents)
		return;
	auto &engine = Engine::Get();
	if (engine.js_dialog_manager_) {
		engine.js_dialog_manager_->CancelDialogs(contents, reset_state);
	}
}

content::JavaScriptDialogManager *Tab::GetJavaScriptDialogManager(content::WebContents *source) {
	if (source != contents_.get())
		return nullptr;
	return Engine::Get().js_dialog_manager();
}

void Tab::BeforeUnloadFired(content::WebContents *tab, bool proceed, bool *proceed_to_fire_unload) {
	if (tab != contents_.get())
		return;
	if (proceed_to_fire_unload)
		*proceed_to_fire_unload = proceed;
	PendingEvent event{RI_BEFOREUNLOAD_COMPLETED,		 profile_, id_, 0, 0, RI_OK, {},
					   contents_->GetVisibleURL().spec()};
	event.boolean_flag = proceed ? 1 : 0;
	Engine::Get().Emit(std::move(event));
}

ri_status TabRespondAuth(uint64_t request_id, int32_t accept, const char *username,
						 const char *password) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (accept && (!username || !password))
		return RI_INVALID_ARGUMENT;
	auto &engine = Engine::Get();
	auto it = engine.pending_auth_requests.find(request_id);
	if (it == engine.pending_auth_requests.end())
		return RI_INVALID_HANDLE;
	base::WeakPtr<SdkLoginDelegate> delegate = it->second;
	if (!delegate) {
		engine.pending_auth_requests.erase(it);
		return RI_INVALID_HANDLE;
	}
	delegate->Resolve(accept != 0, username ? username : "", password ? password : "");
	return RI_OK;
}

ri_status TabRespondJsDialog(uint64_t request_id, int32_t accept, const char *prompt_text) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	return Engine::Get().js_dialog_manager()->Respond(request_id, accept != 0, prompt_text);
}

ri_status TabNeedBeforeUnload(ri_handle tab_id, int32_t *out_needed) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!out_needed)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(tab_id);
	if (!tab)
		return RI_INVALID_HANDLE;
	*out_needed = tab->contents()->NeedToFireBeforeUnloadOrUnloadEvents() ? 1 : 0;
	return RI_OK;
}

ri_status TabDispatchBeforeUnload(ri_handle tab_id, int32_t auto_cancel) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(tab_id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->DispatchBeforeUnload(auto_cancel != 0);
	return RI_OK;
}

ri_status TabRespondColorChooser(uint64_t /*request_id*/, int32_t /*accept*/, uint8_t /*r*/,
								 uint8_t /*g*/, uint8_t /*b*/, uint8_t /*a*/) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	// On Chromium 155 macOS, blink::mojom::ColorChooserFactory::OpenColorChooser
	// is restricted to Android/iOS and ChromeClientImpl unconditionally uses
	// Blink's in-page ColorChooserPopupUIController.
	return RI_UNSUPPORTED;
}

} // namespace riarc::sdk

namespace riarc {

std::unique_ptr<content::LoginDelegate> CreateSDKLoginDelegate(
	const net::AuthChallengeInfo &auth_info, content::WebContents *web_contents,
	content::BrowserContext * /*browser_context*/, const GURL &url,
	base::OnceCallback<void(const std::optional<net::AuthCredentials> &)> auth_required_callback) {
	if (!web_contents)
		return nullptr;
	auto &engine = sdk::Engine::Get();
	sdk::Tab *tab = engine.FindTabByContents(web_contents);
	if (!tab)
		return nullptr;
	if (!engine.callback) {
		std::move(auth_required_callback).Run(std::nullopt);
		return nullptr;
	}
	const uint64_t request_id = engine.Next();
	auto delegate = std::make_unique<sdk::SdkLoginDelegate>(
		request_id, tab->profile(), tab->id(), url.spec(), std::move(auth_required_callback));
	engine.pending_auth_requests.emplace(request_id, delegate->GetWeakPtr());

	sdk::OwnedAuthChallengeData data;
	data.origin = auth_info.challenger.Serialize();
	data.host = auth_info.challenger.host();
	data.port = static_cast<int32_t>(auth_info.challenger.port());
	data.realm = auth_info.realm;
	data.scheme = auth_info.scheme;
	data.is_proxy = auth_info.is_proxy;

	sdk::PendingEvent event{RI_AUTH_REQUESTED, tab->profile(), tab->id(), 0,
							request_id,		   RI_OK,		   {},		  url.spec()};
	event.auth_challenge = std::move(data);
	engine.Emit(std::move(event));
	return delegate;
}

} // namespace riarc
