import SwiftUI

struct ArcKeycapHintPill: View {
	let keycap: ArcModalKeycap
	let isDark: Bool
	let onAccentSurface: Bool

	var body: some View {
		Group {
			switch keycap {
			case .escape:
				Text("ESC")
					.font(.system(size: 9.5, weight: .bold))
					.tracking(0.2)
					.foregroundColor(
						onAccentSurface
							? Color.white.opacity(0.96)
							: (isDark ? Color.white.opacity(0.84) : Color(red: 0.30, green: 0.31, blue: 0.35))
					)
					.lineLimit(1)
					.fixedSize(horizontal: true, vertical: false)
					.padding(.horizontal, 6)
					.frame(height: 20)
			case .returnKey:
				Image(systemName: "return")
					.font(.system(size: 10, weight: .semibold))
					.foregroundColor(
						onAccentSurface
							? Color.white
							: (isDark ? Color.white.opacity(0.84) : Color(red: 0.30, green: 0.31, blue: 0.35))
					)
					.frame(width: 26, height: 20)
			}
		}
		.background(
			RoundedRectangle(cornerRadius: 4.5, style: .continuous)
				.fill(
					onAccentSurface
						? Color.white.opacity(0.16)
						: (isDark ? Color(red: 0.306, green: 0.294, blue: 0.463) : Color.black.opacity(0.095))
				)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 4.5, style: .continuous)
				.strokeBorder(
					onAccentSurface
						? Color.white.opacity(0.45)
						: (isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.04)),
					lineWidth: onAccentSurface ? 0.95 : 0.5
				)
		)
	}
}

struct ArcModalButton: View {
	let title: String
	let role: ArcModalButtonRole
	var keycap: ArcModalKeycap? = nil
	var isEnabled: Bool = true
	var accessibilityID: String? = nil
	let action: () -> Void

	@Environment(\.colorScheme) private var colorScheme
	@State private var hovered = false

	private var isDark: Bool {
		colorScheme == .dark
	}

	private var onAccentSurface: Bool {
		role != .secondary
	}

	private var foregroundColor: Color {
		switch role {
		case .secondary:
			return ArcModalPalette.primaryText(isDark: isDark).opacity(isEnabled ? 0.94 : 0.48)
		case .primary, .destructive:
			return Color.white.opacity(isEnabled ? 1.0 : 0.56)
		}
	}

	private var fillColor: Color {
		switch role {
		case .secondary:
			return ArcModalPalette.secondaryButtonFill(isDark: isDark, hovered: hovered && isEnabled)
		case .primary:
			return ArcModalPalette.primaryButtonFill(isDark: isDark, hovered: hovered && isEnabled)
		case .destructive:
			return ArcModalPalette.destructiveButtonFill(isDark: isDark, hovered: hovered && isEnabled)
		}
	}

	private var borderColor: Color {
		switch role {
		case .secondary:
			return ArcModalPalette.secondaryButtonBorder(isDark: isDark, hovered: hovered && isEnabled)
		case .primary:
			return ArcModalPalette.primaryButtonBorder(isDark: isDark, enabled: isEnabled)
		case .destructive:
			return ArcModalPalette.destructiveButtonBorder(isDark: isDark, enabled: isEnabled)
		}
	}

	private var buttonShadowColor: Color {
		guard isEnabled else { return .clear }
		switch role {
		case .secondary:
			return Color.black.opacity(isDark ? 0.18 : 0.05)
		case .primary:
			return Color(red: 0.24, green: 0.30, blue: 0.96).opacity(isDark ? 0.22 : 0.14)
		case .destructive:
			return Color(red: 0.957, green: 0.216, blue: 0.071).opacity(isDark ? 0.22 : 0.14)
		}
	}

	var body: some View {
		Button {
			guard isEnabled else { return }
			action()
		} label: {
			HStack(spacing: 8) {
				Text(title)
					.font(.system(size: 13.5, weight: onAccentSurface ? .semibold : .medium))
					.foregroundColor(foregroundColor)
					.lineLimit(1)
					.fixedSize(horizontal: true, vertical: false)

				if let keycap {
					ArcKeycapHintPill(keycap: keycap, isDark: isDark, onAccentSurface: onAccentSurface)
						.opacity(isEnabled ? 1.0 : 0.54)
				}
			}
			.padding(.leading, 15)
			.padding(.trailing, keycap == nil ? 15 : 10)
			.frame(height: 40)
			.background(
				RoundedRectangle(cornerRadius: 9, style: .continuous)
					.fill(fillColor)
					.opacity(isEnabled ? 1.0 : 0.48)
					.shadow(color: buttonShadowColor, radius: 1, x: 0, y: 0.75)
			)
			.overlay(
				RoundedRectangle(cornerRadius: 9, style: .continuous)
					.strokeBorder(borderColor, lineWidth: 0.9)
			)
			.contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
		}
		.buttonStyle(.plain)
		.disabled(!isEnabled)
		.onHover { hovered = $0 }
		.transaction { $0.animation = nil }
		.accessibilityIdentifier(accessibilityID ?? title)
	}
}

enum ArcModalTransitionPhase: Equatable {
	case entering
	case presented
	case dismissing
}

final class ArcModalTransitionState: ObservableObject {
	static let alwaysVisible = ArcModalTransitionState(isPresented: true)

	@Published var phase: ArcModalTransitionPhase
	@Published var isPresented: Bool
	@Published var animatesTransitions: Bool
	@Published var resolvedColorScheme: ColorScheme?
	let usesNativeLayerAnimation: Bool

	init(
		isPresented: Bool,
		animatesTransitions: Bool = false,
		resolvedColorScheme: ColorScheme? = nil,
		usesNativeLayerAnimation: Bool = false
	) {
		self.phase = isPresented ? .presented : .entering
		self.isPresented = isPresented
		self.animatesTransitions = animatesTransitions
		self.resolvedColorScheme = resolvedColorScheme
		self.usesNativeLayerAnimation = usesNativeLayerAnimation
	}

	func setPhase(_ newPhase: ArcModalTransitionPhase) {
		phase = newPhase
		isPresented = (newPhase == .presented)
	}
}

struct ArcModalAppearanceBridge<Content: View>: View {
	@ObservedObject var transitionState: ArcModalTransitionState
	let content: Content

	var body: some View {
		if let scheme = transitionState.resolvedColorScheme {
			content.environment(\.colorScheme, scheme)
		} else {
			content
		}
	}
}

private struct ArcModalTransitionStateKey: EnvironmentKey {
	static let defaultValue = ArcModalTransitionState.alwaysVisible
}

extension EnvironmentValues {
	var arcModalTransitionState: ArcModalTransitionState {
		get { self[ArcModalTransitionStateKey.self] }
		set { self[ArcModalTransitionStateKey.self] = newValue }
	}
}

private struct ArcModalCardAnimatedShell<Content: View>: View {
	@ObservedObject var transitionState: ArcModalTransitionState
	let width: CGFloat
	let isDark: Bool
	let onBackdropCancel: () -> Void
	@ViewBuilder let content: () -> Content
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var shouldAnimateSwiftUI: Bool {
		!transitionState.usesNativeLayerAnimation
			&& transitionState.animatesTransitions
			&& !reduceMotion
			&& !ArcMotion.shouldReduceMotion
	}

	private var isVisiblePhase: Bool {
		transitionState.usesNativeLayerAnimation || transitionState.phase == .presented
	}

	private var cardOffsetY: CGFloat {
		guard !transitionState.usesNativeLayerAnimation else { return 0 }
		switch transitionState.phase {
		case .entering:
			return ArcModalPalette.enterCardOffsetY
		case .presented:
			return 0
		case .dismissing:
			return ArcModalPalette.exitCardOffsetY
		}
	}

	private var cardSlideAnimation: Animation? {
		guard shouldAnimateSwiftUI else { return nil }
		return .easeInOut(
			duration: transitionState.phase == .presented
				? ArcModalPalette.presentDuration
				: ArcModalPalette.dismissDuration
		)
	}

	private var cardOpacityAnimation: Animation? {
		guard shouldAnimateSwiftUI else { return nil }
		return transitionState.phase == .presented
			? .easeOut(duration: ArcModalPalette.presentCardFadeDuration)
			: .easeInOut(duration: ArcModalPalette.dismissDuration)
	}

	private var backdropAnimation: Animation? {
		guard shouldAnimateSwiftUI else { return nil }
		return .easeInOut(
			duration: transitionState.phase == .presented
				? ArcModalPalette.presentDuration
				: ArcModalPalette.dismissDuration
		)
	}

	var body: some View {
		GeometryReader { geometry in
			let clampedWidth = geometry.size.width > 0
				? min(width, max(280, geometry.size.width - 32))
				: width
			ZStack {
				Group {
					if transitionState.usesNativeLayerAnimation {
						Color.clear
					} else {
						ArcModalPalette.backdropFill(isDark: isDark)
							.opacity(isVisiblePhase ? 1.0 : 0.0)
							.animation(backdropAnimation, value: transitionState.phase)
					}
				}
				.ignoresSafeArea()
				.contentShape(Rectangle())
				.onTapGesture {
					guard transitionState.phase != .dismissing else { return }
					onBackdropCancel()
				}

				VStack(alignment: .leading, spacing: 20) {
					content()
				}
				.padding(.horizontal, ArcModalPalette.cardHorizontalPadding)
				.padding(.vertical, ArcModalPalette.cardVerticalPadding)
				.frame(width: clampedWidth, alignment: .leading)
				.background(
					RoundedRectangle(cornerRadius: ArcModalPalette.cardCornerRadius, style: .continuous)
						.fill(ArcModalPalette.cardFill(isDark: isDark))
						.shadow(color: Color.black.opacity(isDark ? 0.34 : 0.07), radius: 3, x: 0, y: 1.5)
						.shadow(color: Color.black.opacity(isDark ? 0.40 : 0.12), radius: 14, x: 0, y: 8)
						.shadow(color: Color.black.opacity(isDark ? 0.46 : 0.16), radius: 32, x: 0, y: 16)
				)
				.overlay(
					RoundedRectangle(cornerRadius: ArcModalPalette.cardCornerRadius, style: .continuous)
						.strokeBorder(ArcModalPalette.cardBorder(isDark: isDark), lineWidth: 0.75)
				)
				.opacity(isVisiblePhase ? 1.0 : 0.0)
				.animation(cardOpacityAnimation, value: transitionState.phase)
				.offset(y: cardOffsetY)
				.animation(cardSlideAnimation, value: transitionState.phase)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

struct ArcModalCard<Content: View>: View {
	let width: CGFloat
	let onBackdropCancel: () -> Void
	@ViewBuilder let content: () -> Content

	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.arcModalTransitionState) private var transitionState

	private var isDark: Bool {
		colorScheme == .dark
	}

	init(
		width: CGFloat = ArcModalPalette.defaultCardWidth,
		onBackdropCancel: @escaping () -> Void,
		@ViewBuilder content: @escaping () -> Content
	) {
		self.width = width
		self.onBackdropCancel = onBackdropCancel
		self.content = content
	}

	var body: some View {
		ArcModalCardAnimatedShell(
			transitionState: transitionState,
			width: width,
			isDark: isDark,
			onBackdropCancel: onBackdropCancel,
			content: content
		)
	}
}
