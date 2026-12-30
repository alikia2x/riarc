import Foundation

enum AutoArchiveEvaluator {
	static func staleTodayTabIDs(
		snapshot: WorkspaceSnapshot,
		schedule: AutoArchiveSchedule,
		exemptionsByItemID: [UUID: TabExemptionFlags],
		now: Date
	) -> [UUID] {
		staleTodayTabIDs(
			snapshot: snapshot,
			scheduleForProfile: { _ in schedule },
			exemptionsByItemID: exemptionsByItemID,
			now: now
		)
	}

	static func staleTodayTabIDs(
		snapshot: WorkspaceSnapshot,
		scheduleForProfile: (UUID) -> AutoArchiveSchedule,
		exemptionsByItemID: [UUID: TabExemptionFlags],
		now: Date
	) -> [UUID] {
		snapshot.items.compactMap { item in
			guard item.section == .today, item.kind == .tab else {
				return nil
			}
			guard let threshold = scheduleForProfile(item.profileID).timeInterval else {
				return nil
			}
			if exemptionsByItemID[item.id]?.isProtected == true {
				return nil
			}
			let referenceDate = item.lastActiveAt ?? item.createdAt
			return now.timeIntervalSince(referenceDate) > threshold ? item.id : nil
		}
	}
}

enum TidyTabsOrganizer {
	private struct CategoryRule {
		let title: String
		let exactOrSuffixHosts: [String]
		let prefixHosts: [String]
		let titleKeywords: [String]
	}

	private static let categoryRules: [CategoryRule] = [
		CategoryRule(
			title: "Documentation",
			exactOrSuffixHosts: [
				"developer.apple.com",
				"developer.mozilla.org",
				"mdn.mozilla.org",
				"docs.rs",
				"docs.python.org",
				"doc.rust-lang.org",
				"wikipedia.org",
				"devdocs.io",
				"readthedocs.io",
				"gitbook.io"
			],
			prefixHosts: ["docs.", "doc.", "wiki.", "developer.", "api.", "reference."],
			titleKeywords: ["documentation", "api reference", "specification", "manual", "tutorial"]
		),
		CategoryRule(
			title: "Development",
			exactOrSuffixHosts: [
				"github.com",
				"gitlab.com",
				"bitbucket.org",
				"stackoverflow.com",
				"stackexchange.com",
				"npmjs.com",
				"pypi.org",
				"crates.io",
				"rubygems.org",
				"pkg.go.dev",
				"hub.docker.com",
				"vercel.com",
				"netlify.com",
				"linear.app",
				"localhost",
				"127.0.0.1"
			],
			prefixHosts: ["git.", "ci."],
			titleKeywords: ["pull request", "stack overflow", "repository", "commit", "debugger"]
		),
		CategoryRule(
			title: "Design",
			exactOrSuffixHosts: [
				"figma.com",
				"dribbble.com",
				"behance.net",
				"framer.com",
				"canva.com",
				"sketch.com",
				"coolors.co",
				"fonts.google.com"
			],
			prefixHosts: ["design."],
			titleKeywords: ["figma", "wireframe", "prototype", "design system", "typography", "mockup"]
		),
		CategoryRule(
			title: "Media",
			exactOrSuffixHosts: [
				"youtube.com",
				"youtu.be",
				"vimeo.com",
				"twitch.tv",
				"spotify.com",
				"music.apple.com",
				"soundcloud.com",
				"netflix.com",
				"disneyplus.com",
				"hulu.com",
				"podcasts.apple.com"
			],
			prefixHosts: ["video.", "music.", "podcasts."],
			titleKeywords: ["youtube", "podcast", "livestream", "playlist", "episode"]
		),
		CategoryRule(
			title: "Social",
			exactOrSuffixHosts: [
				"x.com",
				"twitter.com",
				"reddit.com",
				"news.ycombinator.com",
				"mastodon.social",
				"bsky.app",
				"threads.net",
				"linkedin.com",
				"instagram.com",
				"facebook.com",
				"discord.com",
				"slack.com"
			],
			prefixHosts: ["forum.", "community."],
			titleKeywords: ["hacker news", "reddit", "community forum"]
		),
		CategoryRule(
			title: "Shopping",
			exactOrSuffixHosts: [
				"amazon.com",
				"ebay.com",
				"etsy.com",
				"shopify.com",
				"bestbuy.com",
				"target.com",
				"walmart.com",
				"aliexpress.com",
				"ikea.com"
			],
			prefixHosts: ["shop.", "store."],
			titleKeywords: ["shopping cart", "checkout", "wishlist"]
		)
	]

	static func organize(
		items: [SidebarItemRecord],
		spaceID: UUID? = nil
	) -> [(folderTitle: String, itemIDs: [UUID])] {
		let candidates = items
			.filter {
				$0.section == .today
					&& $0.kind == .tab
					&& $0.parentFolderID == nil
					&& (spaceID == nil || $0.spaceID == spaceID)
			}
			.sorted(by: WorkspaceSessionState.sortComparator)

		guard candidates.count >= 2 else { return [] }

		var categoryBuckets: [String: [UUID]] = [:]

		for item in candidates {
			if let category = classifyCategory(for: item) {
				categoryBuckets[category, default: []].append(item.id)
			}
		}

		var result: [(folderTitle: String, itemIDs: [UUID])] = []
		var groupedIDs: Set<UUID> = []

		for rule in categoryRules {
			guard let ids = categoryBuckets[rule.title], ids.count >= 2 else { continue }
			result.append((folderTitle: rule.title, itemIDs: ids))
			groupedIDs.formUnion(ids)
		}

		var hostOrder: [String] = []
		var hostBuckets: [String: [UUID]] = [:]
		for item in candidates where !groupedIDs.contains(item.id) {
			guard let host = normalizedHost(from: item.effectiveURL), !host.isEmpty else {
				continue
			}
			if hostBuckets[host] == nil {
				hostOrder.append(host)
			}
			hostBuckets[host, default: []].append(item.id)
		}

		for host in hostOrder {
			guard let ids = hostBuckets[host], ids.count >= 2 else { continue }
			result.append((folderTitle: host, itemIDs: ids))
		}

		return result
	}

	private static func classifyCategory(for item: SidebarItemRecord) -> String? {
		let host = normalizedHost(from: item.effectiveURL)
		if let host {
			for rule in categoryRules {
				if matchesHost(host, rule: rule) {
					return rule.title
				}
			}
		}

		let titleLower = item.displayTitle.lowercased()
		for rule in categoryRules {
			if rule.titleKeywords.contains(where: { titleLower.contains($0) }) {
				return rule.title
			}
		}
		return nil
	}

	private static func matchesHost(_ host: String, rule: CategoryRule) -> Bool {
		for candidate in rule.exactOrSuffixHosts {
			if host == candidate || host.hasSuffix("." + candidate) {
				return true
			}
		}
		for prefix in rule.prefixHosts {
			if host.hasPrefix(prefix) {
				return true
			}
		}
		return false
	}

	private static func normalizedHost(from rawURL: String?) -> String? {
		guard let rawURL, !rawURL.isEmpty,
		      let host = URL(string: rawURL)?.host?.lowercased(),
		      !host.isEmpty else {
			return nil
		}
		if host.hasPrefix("www.") {
			return String(host.dropFirst(4))
		}
		return host
	}
}
