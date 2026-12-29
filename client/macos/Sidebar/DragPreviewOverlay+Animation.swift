import AppKit
import QuartzCore

// MARK: - Landing, Cancel Flight & DisplayLink Driver

extension DragPreviewOverlay {
	func landPreview(
		to target: DragPreviewLandingTarget,
		updatedDescriptor: DragPreviewItemDescriptor? = nil,
		completion: (() -> Void)? = nil
	) {
		stopAnimationDrivers()
		flushPendingLandingCompletion()
		guard isVisible, panel != nil else {
			isVisible = false; isLanding = false; activeLandingTarget = nil; landingTargetPanelFrameInScreen = .zero
			completion?(); detachAndOrderOut()
			return
		}
		isVisible = false
		dismissGeneration &+= 1
		let generation = dismissGeneration
		activeLandingTarget = target

		if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
			isLanding = false; landingTargetPanelFrameInScreen = .zero
			completion?(); detachAndOrderOut()
			return
		}
		if let updatedDescriptor { descriptor = updatedDescriptor; canvasView?.cardLayer.resetCachedContents() }

		let duration: TimeInterval
		let targetStyle: SidebarDragPreviewStyle
		let targetScaleContext: SidebarDragPreviewScaleContext
		let targetScale: CGFloat
		let targetBox: SidebarDragPreviewMetrics
		let targetOpacity: CGFloat
		let defersOrderOut: Bool

		switch target.mode {
		case let .landOnItem(_, style, cornerRadius, depth):
			duration = max(0.02, landingDuration)
			targetStyle = style; targetScaleContext = Self.defaultScaleContext(for: style); targetScale = 1.0
			let overrideBox = SidebarDragPreviewMetrics(
				width: max(24, min(Self.panelSize.width - 24, target.frameInScreen.width)),
				height: max(24, min(Self.panelSize.height - 16, target.frameInScreen.height)),
				cornerRadius: cornerRadius
			)
			currentMetricsOverride = overrideBox; targetBox = overrideBox; landingDepth = max(0, depth)
			targetOpacity = 1.0; defersOrderOut = true
		case let .absorbIntoAnchor(style, _, absorbScale):
			duration = max(0.02, absorbDuration)
			targetStyle = style; targetScaleContext = .compactDropZone; targetScale = max(0.15, min(1.0, absorbScale))
			currentMetricsOverride = nil; targetBox = currentBox; landingDepth = 0
			targetOpacity = 0.0; defersOrderOut = false
		}

		let startCenter = cardCenterInScreen
		let targetCenter = NSPoint(x: target.frameInScreen.midX, y: target.frameInScreen.midY)
		landingTargetPanelFrameInScreen = NSRect(
			origin: Self.pixelAlignedOrigin(forCenter: targetCenter, backingScaleFactor: currentBackingScaleFactor),
			size: Self.panelSize
		)
		currentStyle = targetStyle; currentScaleContext = targetScaleContext; currentLandingChrome = target.restingChrome
		isLifted = false; isLanding = true; pendingLandingCompletion = completion
		let targetTitleAlpha: CGFloat = (targetStyle == .favoriteTile && descriptor?.isFolder != true) ? 0.0 : 1.0

		startTrack(
			response: duration, targetBox: targetBox, targetScale: targetScale,
			targetOpacity: targetOpacity, targetTitleOpacity: targetTitleAlpha,
			generation: generation,
			kind: .flight(startCenter: startCenter, targetCenter: targetCenter) { [weak self] in
				guard let self, self.dismissGeneration == generation else { return }
				let finish = self.pendingLandingCompletion
				self.pendingLandingCompletion = nil
				finish?()
				if defersOrderOut {
					self.attachedParentWindow?.contentView?.layoutSubtreeIfNeeded()
					self.attachedParentWindow?.layoutIfNeeded()
					DispatchQueue.main.async { [weak self] in
						guard let self, self.dismissGeneration == generation else { return }
						self.isLanding = false; self.detachAndOrderOut()
					}
				} else {
					self.isLanding = false; self.detachAndOrderOut()
				}
			}
		)
	}

	func endPreview(committed: Bool, fadeInPlaceOnCancel: Bool = false, completion: (() -> Void)? = nil) {
		stopAnimationDrivers()
		flushPendingLandingCompletion()
		guard isVisible, panel != nil else {
			isLanding = false; activeLandingTarget = nil; landingTargetPanelFrameInScreen = .zero
			completion?(); hideImmediately()
			return
		}
		isVisible = false
		dismissGeneration &+= 1
		let generation = dismissGeneration
		activeLandingTarget = nil
		landingTargetPanelFrameInScreen = .zero
		if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
			isLanding = false; completion?(); hideImmediately()
			return
		}

		isLanding = true; isLifted = false; pendingLandingCompletion = completion
		let finishBlock: () -> Void = { [weak self] in
			guard let self, self.dismissGeneration == generation else { return }
			self.isLanding = false
			let finish = self.pendingLandingCompletion
			self.pendingLandingCompletion = nil
			finish?(); self.detachAndOrderOut()
		}

		if committed || fadeInPlaceOnCancel {
			let duration = min(committed ? 0.12 : 0.14, max(0.02, absorbDuration * (committed ? 0.6 : 0.7)))
			let scale = committed ? (currentCardScale * 0.90) : currentCardScale
			startTrack(
				response: duration, targetBox: currentBox, targetScale: scale,
				targetOpacity: 0.0, targetTitleOpacity: currentTitleOpacity,
				generation: generation,
				kind: .flight(startCenter: cardCenterInScreen, targetCenter: cardCenterInScreen, completion: finishBlock)
			)
			return
		}

		let targetCenter = NSPoint(x: sourceFrameInScreen.midX, y: sourceFrameInScreen.midY)
		landingTargetPanelFrameInScreen = NSRect(
			origin: Self.pixelAlignedOrigin(forCenter: targetCenter, backingScaleFactor: currentBackingScaleFactor),
			size: Self.panelSize
		)
		currentStyle = initialStyle; currentScaleContext = Self.defaultScaleContext(for: initialStyle)
		let targetBox = Self.metrics(
			for: initialStyle, sidebarWidth: sidebarWidth, sourceWidth: sourceWidth,
			favoriteCount: favoriteCount, isDraggedFavorite: descriptor?.isFavorite ?? false
		)
		let targetTitleAlpha: CGFloat = (initialStyle == .favoriteTile && descriptor?.isFolder != true) ? 0.0 : 1.0
		startTrack(
			response: max(0.02, landingDuration), targetBox: targetBox, targetScale: 1.0,
			targetOpacity: 0.0, targetTitleOpacity: targetTitleAlpha,
			generation: generation,
			kind: .flight(startCenter: cardCenterInScreen, targetCenter: targetCenter, completion: finishBlock)
		)
	}

	func startTrack(
		response: TimeInterval,
		targetBox: SidebarDragPreviewMetrics,
		targetScale: CGFloat,
		targetOpacity: CGFloat,
		targetTitleOpacity: CGFloat,
		generation: UInt64,
		kind: TrackKind
	) {
		activeTrack = AnimationTrack(
			startTime: CACurrentMediaTime(), response: max(0.02, response),
			startBox: currentBox, targetBox: targetBox,
			startScale: currentCardScale, targetScale: targetScale,
			startOpacity: currentOpacity, targetOpacity: targetOpacity,
			startTitleOpacity: currentTitleOpacity, targetTitleOpacity: targetTitleOpacity,
			generation: generation, kind: kind
		)
		startAnimationDriver()
	}

	func startAnimationDriver() {
		stopAnimationDrivers(clearTrack: false)
		if NSApp.activationPolicy() != .prohibited, let canvasView, panel?.screen != nil {
			let link = canvasView.displayLink(target: self, selector: #selector(handleDisplayLinkTick))
			link.add(to: .main, forMode: .common)
			displayLink = link
			return
		}
		let timer = Timer(timeInterval: Self.fallbackTickInterval, repeats: true) { [weak self] _ in
			self?.stepAnimation(now: CACurrentMediaTime())
		}
		RunLoop.main.add(timer, forMode: .common)
		fallbackTimer = timer
	}

	func stopAnimationDrivers(clearTrack: Bool = true) {
		displayLink?.invalidate(); displayLink = nil
		fallbackTimer?.invalidate(); fallbackTimer = nil
		if clearTrack { activeTrack = nil }
	}

	@objc func handleDisplayLinkTick() { stepAnimation(now: CACurrentMediaTime()) }

	func stepAnimation(now: TimeInterval) {
		guard let track = activeTrack, track.generation == dismissGeneration else {
			stopAnimationDrivers()
			return
		}
		let elapsed = now - track.startTime
		let t = Self.criticallyDampedProgress(elapsed: elapsed, response: track.response)
		currentBox = SidebarDragPreviewMetrics(
			width: track.startBox.width + (track.targetBox.width - track.startBox.width) * t,
			height: track.startBox.height + (track.targetBox.height - track.startBox.height) * t,
			cornerRadius: track.startBox.cornerRadius + (track.targetBox.cornerRadius - track.startBox.cornerRadius) * t
		)
		currentCardScale = track.startScale + (track.targetScale - track.startScale) * t
		currentOpacity = track.startOpacity + (track.targetOpacity - track.startOpacity) * t
		currentTitleOpacity = track.startTitleOpacity + (track.targetTitleOpacity - track.startTitleOpacity) * t

		switch track.kind {
		case let .morph(startGrab, targetGrab):
			guard isVisible else { stopAnimationDrivers(); return }
			currentGrabOffsetInScreen = CGSize(
				width: startGrab.width + (targetGrab.width - startGrab.width) * t,
				height: startGrab.height + (targetGrab.height - startGrab.height) * t
			)
			cardCenterInScreen = resolvedCardCenter(cursor: lastCursorInScreen, grabOffset: currentGrabOffsetInScreen)
			commitCardLayer()
			if elapsed >= track.response * 1.8 || t >= 0.996 {
				currentBox = track.targetBox; currentGrabOffsetInScreen = targetGrab
				currentCardScale = track.targetScale; currentOpacity = track.targetOpacity
				currentTitleOpacity = track.targetTitleOpacity
				cardCenterInScreen = resolvedCardCenter(cursor: lastCursorInScreen, grabOffset: targetGrab)
				commitCardLayer(); stopAnimationDrivers()
			}
		case let .flight(startCenter, targetCenter, completion):
			let center = NSPoint(
				x: startCenter.x + (targetCenter.x - startCenter.x) * t,
				y: startCenter.y + (targetCenter.y - startCenter.y) * t
			)
			cardCenterInScreen = pixelAlignedPoint(center)
			commitCardLayer()
			let remaining = hypot(targetCenter.x - center.x, targetCenter.y - center.y)
			if elapsed >= track.response * 1.8 || (t >= 0.996 && remaining <= 0.25) {
				cardCenterInScreen = pixelAlignedPoint(targetCenter)
				currentBox = track.targetBox; currentCardScale = track.targetScale
				currentOpacity = track.targetOpacity; currentTitleOpacity = track.targetTitleOpacity
				commitCardLayer(); stopAnimationDrivers(); completion()
			}
		}
	}

	func commitCardLayer() {
		guard let panel, let canvasView, let descriptor else { return }
		let surface = Self.resolvedSurfaceAppearance(
			style: currentStyle, scaleContext: currentScaleContext, isLifted: isLifted,
			isLanding: isLanding, landingChrome: currentLandingChrome,
			theme: descriptor.activeTheme, isDark: descriptor.isDark
		)
		let aligned = pixelAlignedPoint(cardCenterInScreen)
		let posInOverlay = CGPoint(x: aligned.x - panel.frame.origin.x, y: aligned.y - panel.frame.origin.y)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		canvasView.cardLayer.applyFrame(
			centerInOverlay: posInOverlay, box: currentBox, style: currentStyle, scale: currentCardScale,
			opacity: currentOpacity, titleOpacity: currentTitleOpacity, landingDepth: landingDepth,
			usesRestingInactiveInk: isLanding && currentLandingChrome == .transparentRow,
			surface: surface, descriptor: descriptor, backingScale: currentBackingScaleFactor
		)
		CATransaction.commit()
	}
}
