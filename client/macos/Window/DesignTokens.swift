import AppKit
import QuartzCore
import SwiftUI

/// Centralized layout, corner radius, spacing, typography, and motion tokens
/// for native macOS RiArc chrome, sidebar, and overlay surfaces.
enum DesignTokens {
	enum Window {
		static let defaultSize = NSSize(width: 1280, height: 820)
		static let minSize = NSSize(width: 620, height: 420)
		static let borderWidth: CGFloat = 1
		static let cornerRadius: CGFloat = 12
		static let modernCornerRadius: CGFloat = 16
		static let stageInset: CGFloat = 8
		static let topStageInset: CGFloat = 9
		static let floatingSidebarInset: CGFloat = 5
	}

	enum Sidebar {
		static let defaultWidth: CGFloat = 240
		static let minWidth: CGFloat = 188
		static let maxWidth: CGFloat = 420
		static let outerHorizontalPadding: CGFloat = 8
		static let floatingSurfaceCornerRadius: CGFloat = 10
		static let rowHeight: CGFloat = 36
		static let rowSpacing: CGFloat = 5
		static let rowRadius: CGFloat = 10
		static let tabRowLeadingInset: CGFloat = 10
		static let folderIndentWidth: CGFloat = 14
		static let dividerRowHeight: CGFloat = 14
		static let favoriteTileHeight: CGFloat = 48
		static let favoriteIconSize: CGFloat = 16
		static let favoriteTileRadius: CGFloat = 12
		static let favoriteGridSpacing: CGFloat = 8
		static let trafficLightHostOriginX: CGFloat = 14
		static let trafficLightHostWidth: CGFloat = 60
		static let dragStartThreshold: CGFloat = 4.0
		static let swipeAxisLockThreshold: CGFloat = 4.0
		static let edgeAutoScrollBand: CGFloat = 28
		static let edgeAutoScrollMinSpeed: CGFloat = 40
		static let edgeAutoScrollMaxSpeed: CGFloat = 360
	}

	enum Typography {
		static let tabTitleSize: CGFloat = 13
		static let splitTabTitleSize: CGFloat = 12.5
		static let dividerActionSize: CGFloat = 11
		static let findBarInputSize: CGFloat = 13
		static let folderPreviewSearchSize: CGFloat = 13.5
		static let inlineURLInputSize: CGFloat = 14
		static let commandBarInputSize: CGFloat = 18
	}

	enum Overlay {
		static let popoverShadowPadding: CGFloat = 24
		static let findBarShadowPadding: CGFloat = 32
		static let findBarCornerRadius: CGFloat = 10
		static let commandBarCornerRadius: CGFloat = 12
		static let commandBarCompactWidth: CGFloat = 760
		static let commandBarTopInsetRatio: CGFloat = 1.0 / 3.0
		static let inlineURLBarCornerRadius: CGFloat = 14
		static let inlineURLBarCompactWidth: CGFloat = 340
		static let inlineURLBarPreferredWidth: CGFloat = 520
		static let folderPreviewCardWidth: CGFloat = 278
		static let folderPreviewCardRadius: CGFloat = 12
		static let folderPreviewSearchBarHeight: CGFloat = 42
		static let folderPreviewRowHeight: CGFloat = 48
		static let folderPreviewMaxCardHeight: CGFloat = 356
		static let toastAnchorEdgeInset: CGFloat = 14
		static let toastShareButtonCornerRadius: CGFloat = 8.5
	}

	enum Motion {
		static let hoverTransitionDuration: TimeInterval = 0.12
		static let hoverRevealDuration: TimeInterval = 0.16
		static let themeTransitionDuration: CFTimeInterval = 0.20
		static let folderDrawerDuration: CFTimeInterval = 0.22
		static let toastEntranceFadeDuration: CFTimeInterval = 0.12
		static let toastExitTransformDuration: CFTimeInterval = 0.18
		static let toastExitFadeDuration: CFTimeInterval = 0.16
		static let toastEntranceScale: CGFloat = 0.55
		static let toastEntranceVerticalOffset: CGFloat = -34
		static let toastExitScale: CGFloat = 0.55
		static let toastExitVerticalOffset: CGFloat = -34
		static let springLoadDelay: TimeInterval = 0.35
		static let dropSnapshotHysteresisDelay: TimeInterval = 0.12

		static var reduceMotion: Bool {
			NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		}

		static func effectiveDuration(_ duration: TimeInterval) -> TimeInterval {
			reduceMotion ? 0 : duration
		}

		static func hoverTransitionAnimation() -> Animation {
			.easeOut(duration: hoverTransitionDuration)
		}

		static func hoverRevealAnimation() -> Animation {
			.easeInOut(duration: hoverRevealDuration)
		}
	}
}

typealias MotionTokens = DesignTokens.Motion
