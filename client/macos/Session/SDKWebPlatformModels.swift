import Foundation

struct SDKAuthChallenge: Equatable, Sendable {
	let origin: String
	let host: String
	let port: Int32
	let realm: String
	let scheme: String
	let isProxy: Bool

	init(
		origin: String = "",
		host: String,
		port: Int32 = 0,
		realm: String = "",
		scheme: String = "",
		isProxy: Bool = false
	) {
		self.origin = origin
		self.host = host
		self.port = port
		self.realm = realm
		self.scheme = scheme
		self.isProxy = isProxy
	}

	init?(cData: ri_auth_challenge_data) {
		guard Int(cData.struct_size) >= MemoryLayout<ri_auth_challenge_data>.size else {
			return nil
		}
		self.origin = cData.origin.map { String(cString: $0) } ?? ""
		self.host = cData.host.map { String(cString: $0) } ?? ""
		self.port = cData.port
		self.realm = cData.realm.map { String(cString: $0) } ?? ""
		self.scheme = cData.scheme.map { String(cString: $0) } ?? ""
		self.isProxy = cData.is_proxy != 0
	}

	var displayHost: String {
		if !host.isEmpty {
			if port > 0 && port != 80 && port != 443 {
				return "\(host):\(port)"
			}
			return host
		}
		if let urlHost = URL(string: origin)?.host, !urlHost.isEmpty {
			return urlHost
		}
		return origin.isEmpty ? "This site" : origin
	}
}

enum SDKJsDialogType: Equatable, Sendable {
	case alert
	case confirm
	case prompt
	case beforeUnload

	init(cType: ri_js_dialog_type) {
		switch cType {
		case RI_JS_DIALOG_CONFIRM:
			self = .confirm
		case RI_JS_DIALOG_PROMPT:
			self = .prompt
		case RI_JS_DIALOG_BEFOREUNLOAD:
			self = .beforeUnload
		default:
			self = .alert
		}
	}
}

struct SDKJsDialog: Equatable, Sendable {
	let type: SDKJsDialogType
	let origin: String
	let message: String
	let defaultPromptText: String
	let isReload: Bool

	init(
		type: SDKJsDialogType,
		origin: String = "",
		message: String = "",
		defaultPromptText: String = "",
		isReload: Bool = false
	) {
		self.type = type
		self.origin = origin
		self.message = message
		self.defaultPromptText = defaultPromptText
		self.isReload = isReload
	}

	init?(cData: ri_js_dialog_data, origin: String = "") {
		guard Int(cData.struct_size) >= MemoryLayout<ri_js_dialog_data>.size else {
			return nil
		}
		self.type = SDKJsDialogType(cType: cData.type)
		self.origin = origin
		self.message = cData.message.map { String(cString: $0) } ?? ""
		self.defaultPromptText = cData.default_prompt_text.map { String(cString: $0) } ?? ""
		self.isReload = cData.is_reload != 0
	}

	var displayHost: String {
		if let host = URL(string: origin)?.host, !host.isEmpty {
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}
		return origin
	}
}

struct SDKDownloadPrefs: Equatable, Sendable {
	let directory: String
	let promptForDownload: Bool
}

enum SDKPasswordPromptKind: Equatable, Sendable {
	case save
	case update

	init(cKind: ri_password_prompt_kind) {
		self = (cKind == RI_PASSWORD_PROMPT_UPDATE) ? .update : .save
	}
}

struct SDKPasswordPrompt: Equatable, Identifiable, Sendable {
	let requestID: UInt64
	let tabHandle: ri_handle
	let kind: SDKPasswordPromptKind
	let origin: String
	let username: String
	let passwordLength: Int
	let canNeverSave: Bool

	var id: UInt64 { requestID }

	init(
		requestID: UInt64,
		tabHandle: ri_handle,
		kind: SDKPasswordPromptKind,
		origin: String,
		username: String,
		passwordLength: Int = 0,
		canNeverSave: Bool = false
	) {
		self.requestID = requestID
		self.tabHandle = tabHandle
		self.kind = kind
		self.origin = origin
		self.username = username
		self.passwordLength = max(0, passwordLength)
		self.canNeverSave = canNeverSave
	}

	init?(requestID: UInt64, tabHandle: ri_handle, cData: ri_password_prompt_data) {
		guard Int(cData.struct_size) >= MemoryLayout<ri_password_prompt_data>.size else {
			return nil
		}
		self.requestID = requestID
		self.tabHandle = tabHandle
		self.kind = SDKPasswordPromptKind(cKind: cData.kind)
		self.origin = cData.origin.map { String(cString: $0) } ?? ""
		self.username = cData.username.map { String(cString: $0) } ?? ""
		self.passwordLength = Int(cData.password_length)
		self.canNeverSave = cData.can_never_save != 0
	}

	var maskedPassword: String {
		passwordLength > 0 ? String(repeating: "•", count: min(12, max(6, passwordLength))) : "••••••••"
	}

	var displayHost: String {
		if let host = URL(string: origin)?.host, !host.isEmpty {
			return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
		}
		return origin.isEmpty ? "This site" : origin
	}

	var canOfferNever: Bool {
		kind == .save && canNeverSave
	}
}

enum SDKAutofillPromptKind: Equatable, Sendable {
	case saveAddress
	case updateAddress
	case saveCard
	case saveCVC

	init(cKind: ri_autofill_prompt_kind) {
		switch cKind {
		case RI_AUTOFILL_PROMPT_UPDATE_ADDRESS:
			self = .updateAddress
		case RI_AUTOFILL_PROMPT_SAVE_CARD:
			self = .saveCard
		case RI_AUTOFILL_PROMPT_SAVE_CVC:
			self = .saveCVC
		default:
			self = .saveAddress
		}
	}
}

struct SDKAutofillPrompt: Equatable, Identifiable, Sendable {
	let requestID: UInt64
	let tabHandle: ri_handle
	let kind: SDKAutofillPromptKind
	let title: String
	let summary: String
	let detail: String
	let acceptLabel: String
	let declineLabel: String
	let fullName: String
	let streetAddress: String
	let city: String
	let state: String
	let postalCode: String
	let countryCode: String
	let phoneNumber: String
	let emailAddress: String
	let cardHolderName: String
	let cardLastFour: String
	let cardNetwork: String
	let cardExpMonth: Int32
	let cardExpYear: Int32
	let isUploadSave: Bool

	var id: UInt64 { requestID }

	init(
		requestID: UInt64,
		tabHandle: ri_handle,
		kind: SDKAutofillPromptKind,
		title: String = "",
		summary: String = "",
		detail: String = "",
		acceptLabel: String = "",
		declineLabel: String = "",
		fullName: String = "",
		streetAddress: String = "",
		city: String = "",
		state: String = "",
		postalCode: String = "",
		countryCode: String = "",
		phoneNumber: String = "",
		emailAddress: String = "",
		cardHolderName: String = "",
		cardLastFour: String = "",
		cardNetwork: String = "",
		cardExpMonth: Int32 = 0,
		cardExpYear: Int32 = 0,
		isUploadSave: Bool = false
	) {
		self.requestID = requestID
		self.tabHandle = tabHandle
		self.kind = kind
		self.title = title
		self.summary = summary
		self.detail = detail
		self.acceptLabel = acceptLabel
		self.declineLabel = declineLabel
		self.fullName = fullName
		self.streetAddress = streetAddress
		self.city = city
		self.state = state
		self.postalCode = postalCode
		self.countryCode = countryCode
		self.phoneNumber = phoneNumber
		self.emailAddress = emailAddress
		self.cardHolderName = cardHolderName
		self.cardLastFour = cardLastFour
		self.cardNetwork = cardNetwork
		self.cardExpMonth = cardExpMonth
		self.cardExpYear = cardExpYear
		self.isUploadSave = isUploadSave
	}

	init?(requestID: UInt64, tabHandle: ri_handle, cData: ri_autofill_prompt_data) {
		guard Int(cData.struct_size) >= MemoryLayout<ri_autofill_prompt_data>.size else {
			return nil
		}
		self.requestID = requestID
		self.tabHandle = tabHandle
		self.kind = SDKAutofillPromptKind(cKind: cData.kind)
		self.title = cData.title.map { String(cString: $0) } ?? ""
		self.summary = cData.summary.map { String(cString: $0) } ?? ""
		self.detail = cData.detail.map { String(cString: $0) } ?? ""
		self.acceptLabel = cData.accept_label.map { String(cString: $0) } ?? ""
		self.declineLabel = cData.decline_label.map { String(cString: $0) } ?? ""
		self.fullName = cData.full_name.map { String(cString: $0) } ?? ""
		self.streetAddress = cData.street_address.map { String(cString: $0) } ?? ""
		self.city = cData.city.map { String(cString: $0) } ?? ""
		self.state = cData.state.map { String(cString: $0) } ?? ""
		self.postalCode = cData.postal_code.map { String(cString: $0) } ?? ""
		self.countryCode = cData.country_code.map { String(cString: $0) } ?? ""
		self.phoneNumber = cData.phone_number.map { String(cString: $0) } ?? ""
		self.emailAddress = cData.email_address.map { String(cString: $0) } ?? ""
		self.cardHolderName = cData.card_holder_name.map { String(cString: $0) } ?? ""
		self.cardLastFour = cData.card_last_four.map { String(cString: $0) } ?? ""
		self.cardNetwork = cData.card_network.map { String(cString: $0) } ?? ""
		self.cardExpMonth = cData.card_exp_month
		self.cardExpYear = cData.card_exp_year
		self.isUploadSave = cData.is_upload_save != 0
	}

	var resolvedTitle: String {
		if !title.isEmpty { return title }
		switch kind {
		case .saveAddress: return "Save address?"
		case .updateAddress: return "Update address?"
		case .saveCard: return "Save card?"
		case .saveCVC: return "Save security code?"
		}
	}

	var resolvedAcceptLabel: String {
		if !acceptLabel.isEmpty { return acceptLabel }
		return kind == .updateAddress ? "Update" : "Save"
	}

	var resolvedDeclineLabel: String {
		if !declineLabel.isEmpty { return declineLabel }
		return "No thanks"
	}

	var resolvedPrimaryLine: String {
		if !summary.isEmpty { return summary }
		switch kind {
		case .saveAddress, .updateAddress:
			return [fullName, streetAddress].filter { !$0.isEmpty }.joined(separator: ", ")
		case .saveCard, .saveCVC:
			let brand = cardNetwork.isEmpty ? "Card" : cardNetwork
			return cardLastFour.isEmpty ? brand : "\(brand) •••• \(cardLastFour)"
		}
	}

	var resolvedSecondaryLine: String {
		if !detail.isEmpty { return detail }
		switch kind {
		case .saveAddress, .updateAddress:
			let locality = [city, state, postalCode].filter { !$0.isEmpty }.joined(separator: " ")
			return [locality, emailAddress, phoneNumber].filter { !$0.isEmpty }.joined(separator: " · ")
		case .saveCard, .saveCVC:
			if cardExpMonth > 0 && cardExpYear > 0 {
				let month = String(format: "%02d", cardExpMonth)
				return "\(month)/\(cardExpYear)"
			}
			return cardHolderName
		}
	}
}

enum StageCredentialPrompt: Equatable, Identifiable, Sendable {
	case password(SDKPasswordPrompt)
	case autofill(SDKAutofillPrompt)

	var id: String {
		switch self {
		case .password(let p): return "password:\(p.requestID)"
		case .autofill(let a): return "autofill:\(a.requestID)"
		}
	}

	var requestID: UInt64 {
		switch self {
		case .password(let p): return p.requestID
		case .autofill(let a): return a.requestID
		}
	}

	var tabHandle: ri_handle {
		switch self {
		case .password(let p): return p.tabHandle
		case .autofill(let a): return a.tabHandle
		}
	}
}
