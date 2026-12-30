import AppKit
import SwiftUI

enum SidebarIconPickerTab: String, CaseIterable, Equatable {
	case emoji
	case icon

	var title: String {
		switch self {
		case .emoji: return "Emoji"
		case .icon: return "Icon"
		}
	}
}

enum SidebarEmojiCategory: String, CaseIterable, Identifiable {
	case smileys
	case nature
	case food
	case activities
	case travel
	case objects
	case symbols
	case flags

	var id: String { rawValue }

	var title: String {
		switch self {
		case .smileys: return "Smileys & People"
		case .nature: return "Animals & Nature"
		case .food: return "Food & Drink"
		case .activities: return "Activities"
		case .travel: return "Travel & Places"
		case .objects: return "Objects"
		case .symbols: return "Symbols"
		case .flags: return "Flags"
		}
	}

	var barSymbol: String {
		switch self {
		case .smileys: return "face.smiling"
		case .nature: return "sun.max"
		case .food: return "cup.and.saucer"
		case .activities: return "rosette"
		case .travel: return "box.truck"
		case .objects: return "gift"
		case .symbols: return "heart"
		case .flags: return "flag"
		}
	}
}

enum SidebarSymbolCategory: String, CaseIterable, Identifiable {
	case featured

	var id: String { rawValue }

	var title: String {
		switch self {
		case .featured: return "Icons"
		}
	}

	var barSymbol: String {
		switch self {
		case .featured: return "star"
		}
	}
}

struct SidebarEmojiEntry: Identifiable, Hashable {
	let emoji: String
	let keywords: String
	let category: SidebarEmojiCategory

	var id: String { emoji }
}

struct SidebarSymbolEntry: Identifiable, Hashable {
	let name: String
	let keywords: String
	let category: SidebarSymbolCategory

	var id: String { name }
}

enum SidebarIconPickerCatalog {
	static func isValidSystemSymbol(_ name: String) -> Bool {
		let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return false }
		if ArcCustomSpaceIcon.resolved(from: trimmed) != nil {
			return true
		}
		if ArcSpaceIconCatalog.entry(for: trimmed) != nil {
			return true
		}
		return NSImage(systemSymbolName: trimmed, accessibilityDescription: nil) != nil
	}

	static func containsEmojiScalar(_ text: String) -> Bool {
		text.unicodeScalars.contains { scalar in
			scalar.properties.isEmojiPresentation
				|| (scalar.properties.isEmoji && scalar.value > 0x238C)
		}
	}

	static func searchEmojis(query: String) -> [SidebarEmojiEntry] {
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return allEmojis }
		let tokens = trimmed
			.lowercased()
			.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" })
			.map(String.init)
		var results: [SidebarEmojiEntry] = []
		var seen = Set<String>()

		if trimmed.count == 1, containsEmojiScalar(trimmed), !seen.contains(trimmed) {
			seen.insert(trimmed)
			results.append(SidebarEmojiEntry(emoji: trimmed, keywords: trimmed, category: .smileys))
		}

		for entry in allEmojis {
			if seen.contains(entry.emoji) { continue }
			let haystack = "\(entry.keywords) \(entry.category.title.lowercased())"
			if entry.emoji == trimmed || tokens.allSatisfy({ haystack.contains($0) }) {
				seen.insert(entry.emoji)
				results.append(entry)
			}
		}
		return results
	}

	static func searchSymbols(query: String) -> [SidebarSymbolEntry] {
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else { return validatedSymbols }

		let lowered = trimmed.lowercased()
		let tokens = lowered
			.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" })
			.map(String.init)

		var results: [SidebarSymbolEntry] = []
		var seen = Set<String>()

		for entry in validatedSymbols {
			if seen.contains(entry.name) { continue }
			let normalizedName = entry.name.replacingOccurrences(of: ".", with: " ")
			let haystack = "\(entry.name) \(normalizedName) \(entry.keywords)"
			if tokens.allSatisfy({ haystack.contains($0) }) {
				seen.insert(entry.name)
				results.append(entry)
			}
		}

		var directCandidates: [String] = [lowered]
		if tokens.count > 1 {
			let dotJoined = tokens.joined(separator: ".")
			directCandidates.append(dotJoined)
			directCandidates.append("\(dotJoined).fill")
		} else if let single = tokens.first {
			directCandidates.append("\(single).fill")
		}
		for candidate in directCandidates where !seen.contains(candidate) && isValidSystemSymbol(candidate) {
			seen.insert(candidate)
			results.append(SidebarSymbolEntry(name: candidate, keywords: candidate, category: .featured))
		}

		return results
	}

	static func emojis(in category: SidebarEmojiCategory) -> [SidebarEmojiEntry] {
		emojisByCategory[category] ?? []
	}

	static func symbols(in category: SidebarSymbolCategory) -> [SidebarSymbolEntry] {
		switch category {
		case .featured:
			return validatedSymbols
		}
	}

	private static let emojisByCategory: [SidebarEmojiCategory: [SidebarEmojiEntry]] = {
		Dictionary(grouping: allEmojis, by: \.category)
	}()

	static let validatedSymbols: [SidebarSymbolEntry] = {
		ArcSpaceIconCatalog.all.map { entry in
			SidebarSymbolEntry(
				name: entry.token,
				keywords: "\(entry.title.lowercased()) \(entry.arcName.lowercased()) \(entry.keywords)",
				category: .featured
			)
		}
	}()

	static let allEmojis: [SidebarEmojiEntry] = {
		func make(_ category: SidebarEmojiCategory, _ pairs: [(String, String)]) -> [SidebarEmojiEntry] {
			pairs.map { SidebarEmojiEntry(emoji: $0.0, keywords: $0.1, category: category) }
		}
		return make(.smileys, [
			("😀", "grinning happy smile face"),
			("😃", "smiley happy grin face"),
			("😄", "smile happy joy laugh"),
			("😁", "grin beam smile teeth"),
			("😆", "laughing squint haha funny"),
			("😅", "sweat smile relief nervous"),
			("🤣", "rofl laugh rolling floor funny"),
			("😂", "joy tears laugh funny"),
			("🙂", "slightly smiling pleasant"),
			("🙃", "upside down silly"),
			("🫠", "melting face hot"),
			("😉", "wink flirt playful"),
			("😊", "blush happy warm smile"),
			("😇", "innocent halo angel"),
			("🥰", "smiling hearts love adore"),
			("😍", "heart eyes love crush"),
			("🤩", "star struck excited wow"),
			("😘", "kiss heart blow love"),
			("😗", "kissing face"),
			("☺️", "relaxed warm smile"),
			("😚", "kissing closed eyes"),
			("😙", "kissing smiling eyes"),
			("🥲", "smiling tear proud bittersweet"),
			("😋", "yum delicious tongue"),
			("😛", "stuck out tongue playful"),
			("😜", "wink tongue crazy silly"),
			("🤪", "zany goofy wild"),
			("😝", "squinting tongue silly"),
			("🤑", "money mouth rich dollar"),
			("🤗", "hugging warm embrace"),
			("🤭", "hand over mouth giggle oops"),
			("🫢", "open eyes hand mouth gasp"),
			("🫣", "peeking eye shy"),
			("🤫", "shushing quiet secret"),
			("🤔", "thinking ponder hmm idea"),
			("🫡", "saluting respect yes sir"),
			("🤐", "zipper mouth quiet secret"),
			("🤨", "raised eyebrow skeptic"),
			("😐", "neutral poker face"),
			("😑", "expressionless blank"),
			("😶", "no mouth silent"),
			("😏", "smirk sly confident"),
			("😒", "unamused annoyed"),
			("🙄", "eye roll whatever"),
			("😬", "grimace awkward"),
			("😮‍💨", "exhale sigh relief"),
			("😌", "relieved calm peaceful"),
			("😔", "pensive sad thoughtful"),
			("😪", "sleepy tired"),
			("🤤", "drooling hungry"),
			("😴", "sleeping zzz tired nap"),
			("😷", "mask sick medical"),
			("🤒", "thermometer sick fever"),
			("🤕", "bandage hurt injury"),
			("🤢", "nauseated sick green"),
			("🤮", "vomiting sick"),
			("🤧", "sneezing cold tissue"),
			("🥵", "hot face heat"),
			("🥶", "cold face freezing"),
			("🥴", "woozy dizzy"),
			("😵", "dizzy knocked out"),
			("🤯", "exploding head mind blown"),
			("🤠", "cowboy hat western"),
			("🥳", "party celebrate birthday"),
			("🥸", "disguised glasses mustache"),
			("😎", "sunglasses cool chill"),
			("🤓", "nerd glasses geek study"),
			("🧐", "monocle inspect detective"),
			("😕", "confused unsure"),
			("🫤", "diagonal mouth meh"),
			("😟", "worried anxious"),
			("🙁", "slightly frowning sad"),
			("😮", "open mouth surprised"),
			("😯", "hushed amazed"),
			("😲", "astonished shocked"),
			("😳", "flushed embarrassed"),
			("🥺", "pleading puppy eyes"),
			("🥹", "holding back tears touched"),
			("😦", "frowning open mouth"),
			("😧", "anguished stressed"),
			("😨", "fearful scared"),
			("😰", "anxious sweat nervous"),
			("😥", "sad relieved"),
			("😢", "crying tear sad"),
			("😭", "loudly crying sobbing"),
			("😱", "screaming fear shock"),
			("😖", "confounded frustrated"),
			("😣", "persevering struggle"),
			("😞", "disappointed sad"),
			("😓", "downcast sweat"),
			("😩", "weary exhausted"),
			("😫", "tired frustrated"),
			("🥱", "yawning sleepy bored"),
			("😤", "triumph steam angry"),
			("😡", "pouting angry mad red"),
			("😠", "angry mad upset"),
			("🤬", "cursing swearing angry"),
			("😈", "smiling imp devil"),
			("💀", "skull dead skeleton"),
			("💩", "poop funny"),
			("🤡", "clown circus"),
			("👻", "ghost halloween spooky"),
			("👽", "alien space ufo"),
			("👾", "alien monster arcade game"),
			("🤖", "robot ai bot tech"),
			("👋", "wave hello hi goodbye"),
			("🤚", "raised back hand"),
			("✋", "raised hand stop"),
			("👌", "ok hand perfect"),
			("✌️", "victory peace hand"),
			("🤞", "crossed fingers luck"),
			("🤟", "love you gesture rock"),
			("🤘", "rock on metal horns"),
			("👍", "thumbs up approve like yes"),
			("👎", "thumbs down dislike no"),
			("👏", "clap applause congrats"),
			("🙌", "raising hands hooray celebrate"),
			("🫶", "heart hands love"),
			("🤝", "handshake deal partner"),
			("🙏", "folded hands please thanks pray"),
			("✍️", "writing hand note"),
			("💪", "flexed biceps strong gym"),
			("🧠", "brain smart think mind"),
			("👀", "eyes look watch see"),
			("👤", "bust silhouette user profile"),
			("👥", "people group team users"),
			("🧑‍💻", "technologist developer coder engineer"),
			("🧑‍🎨", "artist painter design creative"),
			("🧑‍🔬", "scientist lab research"),
			("🧑‍🚀", "astronaut space rocket"),
			("🧑‍🏫", "teacher school learn"),
			("🧑‍🎓", "student graduate study"),
			("🧑‍🍳", "chef cook kitchen"),
			("🦸", "superhero hero cape"),
			("🧙", "mage wizard magic")
		]) + make(.nature, [
			("🐶", "dog puppy pet"),
			("🐱", "cat kitty pet"),
			("🐭", "mouse rodent"),
			("🐹", "hamster cute pet"),
			("🐰", "rabbit bunny"),
			("🦊", "fox clever orange"),
			("🐻", "bear grizzly"),
			("🐼", "panda bamboo"),
			("🐻‍❄️", "polar bear arctic"),
			("🐨", "koala australia"),
			("🐯", "tiger wild"),
			("🦁", "lion king safari"),
			("🐮", "cow farm milk"),
			("🐷", "pig farm"),
			("🐸", "frog amphibian green"),
			("🐵", "monkey ape"),
			("🙈", "see no evil monkey"),
			("🙉", "hear no evil monkey"),
			("🙊", "speak no evil monkey"),
			("🐔", "chicken bird"),
			("🐧", "penguin arctic linux"),
			("🐦", "bird tweet"),
			("🐤", "chick baby bird"),
			("🦆", "duck pond"),
			("🦅", "eagle hawk bird"),
			("🦉", "owl wise night"),
			("🦇", "bat night"),
			("🐺", "wolf pack"),
			("🐴", "horse equestrian"),
			("🦄", "unicorn magic fantasy"),
			("🐝", "bee honey insect"),
			("🦋", "butterfly nature"),
			("🐌", "snail slow"),
			("🐞", "ladybug insect"),
			("🐢", "turtle slow shell"),
			("🐍", "snake python reptile"),
			("🦎", "lizard gecko"),
			("🐙", "octopus sea marine"),
			("🦑", "squid ocean"),
			("🦀", "crab rust beach"),
			("🐠", "tropical fish ocean"),
			("🐬", "dolphin ocean"),
			("🐳", "whale docker ocean"),
			("🦈", "shark ocean"),
			("🦕", "dinosaur sauropod"),
			("🦖", "t rex dinosaur"),
			("🐾", "paw prints animal pet"),
			("🌵", "cactus desert plant"),
			("🎄", "christmas tree holiday"),
			("🌲", "evergreen pine forest"),
			("🌳", "deciduous tree park"),
			("🌴", "palm tree beach tropical"),
			("🪴", "potted plant houseplant"),
			("🌱", "seedling sprout grow"),
			("🌿", "herb leaf nature green"),
			("☘️", "shamrock clover lucky"),
			("🍀", "four leaf clover lucky"),
			("🍁", "maple leaf autumn fall"),
			("🍂", "fallen leaf autumn"),
			("🍃", "leaf wind fluttering"),
			("🍄", "mushroom fungi"),
			("💐", "bouquet flowers"),
			("🌷", "tulip flower spring"),
			("🌹", "rose flower love"),
			("🌺", "hibiscus flower tropical"),
			("🌸", "cherry blossom sakura pink"),
			("🌼", "blossom flower yellow"),
			("🌻", "sunflower bright summer"),
			("🌞", "sun face bright"),
			("☀️", "sun sunny weather bright"),
			("🌤️", "sun behind cloud weather"),
			("⛅", "partly cloudy weather"),
			("☁️", "cloud weather sky"),
			("🌧️", "rain cloud weather"),
			("⛈️", "thunderstorm storm lightning"),
			("🌩️", "lightning cloud"),
			("❄️", "snowflake winter cold ice"),
			("🌈", "rainbow pride colors"),
			("🔥", "fire flame hot lit"),
			("💧", "droplet water rain"),
			("🌊", "ocean wave sea surf"),
			("🌙", "crescent moon night"),
			("🌕", "full moon night"),
			("⭐", "star favorite"),
			("🌟", "glowing star bright"),
			("✨", "sparkles magic shiny"),
			("⚡", "lightning bolt zap fast energy"),
			("☄️", "comet space meteor"),
			("🪐", "ringed planet saturn space"),
			("🌍", "earth globe europe africa world"),
			("🌎", "earth globe americas world"),
			("🌏", "earth globe asia world")
		]) + make(.food, [
			("🍏", "green apple fruit"),
			("🍎", "red apple fruit"),
			("🍐", "pear fruit"),
			("🍊", "tangerine orange citrus"),
			("🍋", "lemon citrus sour"),
			("🍌", "banana fruit"),
			("🍉", "watermelon summer fruit"),
			("🍇", "grapes wine fruit"),
			("🍓", "strawberry berry fruit"),
			("🫐", "blueberries fruit"),
			("🍒", "cherries fruit"),
			("🍑", "peach fruit"),
			("🥭", "mango tropical fruit"),
			("🍍", "pineapple tropical"),
			("🥥", "coconut tropical"),
			("🥑", "avocado green healthy"),
			("🍅", "tomato vegetable"),
			("🌶️", "hot pepper spicy"),
			("🌽", "corn vegetable"),
			("🥕", "carrot vegetable"),
			("🥔", "potato food"),
			("🥐", "croissant bakery french"),
			("🍞", "bread loaf bakery"),
			("🥖", "baguette bread french"),
			("🥨", "pretzel snack"),
			("🧀", "cheese dairy"),
			("🥚", "egg breakfast"),
			("🍳", "cooking frying pan breakfast"),
			("🥞", "pancakes breakfast"),
			("🧇", "waffle breakfast"),
			("🥓", "bacon breakfast"),
			("🍔", "hamburger burger fast food"),
			("🍟", "french fries snack"),
			("🍕", "pizza slice italian"),
			("🌭", "hot dog food"),
			("🥪", "sandwich lunch"),
			("🌮", "taco mexican"),
			("🌯", "burrito wrap"),
			("🥗", "salad healthy green"),
			("🍝", "spaghetti pasta italian"),
			("🍜", "ramen noodles soup bowl"),
			("🍲", "pot food stew"),
			("🍛", "curry rice"),
			("🍣", "sushi japanese"),
			("🍱", "bento box lunch"),
			("🥟", "dumpling gyoza"),
			("🍤", "fried shrimp tempura"),
			("🍙", "rice ball onigiri"),
			("🍚", "cooked rice bowl"),
			("🍦", "soft ice cream dessert"),
			("🍧", "shaved ice dessert"),
			("🍨", "ice cream dessert"),
			("🍩", "doughnut donut sweet"),
			("🍪", "cookie snack"),
			("🎂", "birthday cake celebrate"),
			("🍰", "shortcake dessert"),
			("🧁", "cupcake sweet"),
			("🍫", "chocolate bar candy"),
			("🍬", "candy sweet"),
			("🍿", "popcorn movie snack"),
			("☕", "coffee espresso cafe hot"),
			("🫖", "teapot tea"),
			("🍵", "matcha green tea cup"),
			("🧋", "bubble tea boba"),
			("🧃", "juice box drink"),
			("🥤", "cup straw soda drink"),
			("🍺", "beer mug pub"),
			("🍻", "beers cheers clink"),
			("🥂", "champagne glasses toast celebrate"),
			("🍷", "wine glass"),
			("🍸", "cocktail martini"),
			("🍹", "tropical drink"),
			("🍽️", "fork knife plate dining")
		]) + make(.activities, [
			("⚽", "soccer football sport"),
			("🏀", "basketball sport"),
			("🏈", "american football sport"),
			("⚾", "baseball sport"),
			("🥎", "softball sport"),
			("🎾", "tennis sport"),
			("🏐", "volleyball sport"),
			("🏉", "rugby sport"),
			("🎱", "pool 8 ball billiards"),
			("🏓", "ping pong table tennis"),
			("🏸", "badminton sport"),
			("🏒", "ice hockey sport"),
			("⛳", "golf flag sport"),
			("🏹", "bow arrow archery target"),
			("🎣", "fishing pole fish"),
			("🥊", "boxing glove fight"),
			("🥋", "martial arts karate"),
			("⛷️", "skier snow winter"),
			("🏂", "snowboarder snow winter"),
			("🏋️", "weight lifting gym fitness"),
			("🚴", "cycling bike bicycle"),
			("🏊", "swimming pool sport"),
			("🧗", "climbing rock sport"),
			("🧘", "yoga meditation zen calm"),
			("🏃", "running runner sprint"),
			("🏆", "trophy winner award champion"),
			("🥇", "first place gold medal"),
			("🥈", "second place silver medal"),
			("🥉", "third place bronze medal"),
			("🏅", "sports medal award"),
			("🎖️", "military medal honor"),
			("🎗️", "reminder ribbon"),
			("🎫", "ticket event pass"),
			("🎟️", "admission tickets"),
			("🎪", "circus tent"),
			("🎭", "performing arts theater drama"),
			("🎨", "artist palette paint design art"),
			("🎬", "clapper board movie film"),
			("🎤", "microphone karaoke podcast"),
			("🎧", "headphones audio music listen"),
			("🎼", "musical score notes"),
			("🎹", "piano keyboard music"),
			("🥁", "drum music beat"),
			("🎷", "saxophone jazz music"),
			("🎸", "guitar rock music"),
			("🎻", "violin classical music"),
			("🎲", "game die dice board"),
			("♟️", "chess pawn strategy"),
			("🎯", "bullseye dart target goal"),
			("🎳", "bowling sport"),
			("🎮", "video game controller gaming"),
			("🕹️", "joystick arcade game"),
			("🧩", "puzzle piece jigsaw"),
			("🎉", "party popper celebrate confetti"),
			("🎊", "confetti ball celebrate"),
			("🎈", "balloon party")
		]) + make(.travel, [
			("🚗", "car automobile drive"),
			("🚕", "taxi cab"),
			("🚙", "suv car"),
			("🚌", "bus transit"),
			("🚎", "trolleybus transit"),
			("🏎️", "racing car fast f1"),
			("🚓", "police car"),
			("🚑", "ambulance medical"),
			("🚒", "fire engine truck"),
			("🚐", "minibus van"),
			("🚚", "delivery truck shipping"),
			("🚜", "tractor farm"),
			("🚲", "bicycle bike cycle"),
			("🛵", "motor scooter"),
			("🏍️", "motorcycle bike"),
			("🚄", "high speed train shinkansen"),
			("🚆", "train rail"),
			("🚇", "metro subway transit"),
			("🚊", "tram transit"),
			("✈️", "airplane flight travel"),
			("🛫", "airplane departure takeoff"),
			("🛬", "airplane arrival landing"),
			("🚁", "helicopter"),
			("🚀", "rocket launch space startup fast"),
			("🛸", "flying saucer ufo space"),
			("⛵", "sailboat sailing ocean"),
			("🚤", "speedboat boat"),
			("🚢", "ship cruise sea"),
			("⚓", "anchor marine harbor"),
			("⛽", "fuel pump gas"),
			("🚦", "traffic light"),
			("🗺️", "world map travel"),
			("🧭", "compass navigate explore"),
			("🏔️", "snow capped mountain peak"),
			("⛰️", "mountain nature"),
			("🌋", "volcano lava"),
			("🏕️", "camping tent outdoor"),
			("🏖️", "beach umbrella vacation"),
			("🏜️", "desert sand"),
			("🏝️", "desert island tropical"),
			("🏞️", "national park nature"),
			("🏟️", "stadium arena"),
			("🏛️", "classical building museum"),
			("🏗️", "building construction"),
			("🏠", "house home"),
			("🏡", "house garden home"),
			("🏢", "office building work"),
			("🏥", "hospital health"),
			("🏦", "bank finance money"),
			("🏨", "hotel stay travel"),
			("🏫", "school education"),
			("🏬", "department store shop"),
			("🏰", "castle palace"),
			("🗼", "tokyo tower japan"),
			("🗽", "statue liberty new york"),
			("⛺", "tent camp"),
			("🌃", "night stars city"),
			("🌄", "sunrise mountains"),
			("🌅", "sunrise ocean"),
			("🌆", "cityscape dusk"),
			("🌇", "sunset city"),
			("🌉", "bridge night")
		]) + make(.objects, [
			("⌚", "watch time"),
			("📱", "mobile phone iphone"),
			("💻", "laptop computer macbook code work"),
			("🖥️", "desktop computer monitor"),
			("⌨️", "keyboard typing"),
			("🖱️", "computer mouse"),
			("🖨️", "printer office"),
			("💾", "floppy disk save"),
			("💿", "optical disc cd"),
			("📀", "dvd disc"),
			("📷", "camera photo"),
			("📸", "camera flash photo"),
			("📹", "video camera record"),
			("🎥", "movie camera film"),
			("📺", "television tv screen"),
			("📻", "radio"),
			("🎙️", "studio microphone podcast"),
			("🎚️", "level slider audio"),
			("🎛️", "control knobs synth"),
			("⏱️", "stopwatch timer"),
			("⏲️", "timer clock"),
			("⏰", "alarm clock wake"),
			("🕰️", "mantelpiece clock"),
			("⌛", "hourglass done time"),
			("⏳", "hourglass flowing time"),
			("📡", "satellite antenna signal"),
			("🔋", "battery power"),
			("🔌", "electric plug power"),
			("💡", "light bulb idea bright"),
			("🔦", "flashlight torch"),
			("🕯️", "candle light"),
			("🧯", "fire extinguisher"),
			("💰", "money bag finance rich"),
			("💵", "dollar banknote cash"),
			("💳", "credit card pay"),
			("💎", "gem stone diamond jewel"),
			("⚖️", "balance scale justice law"),
			("🧰", "toolbox tools"),
			("🔧", "wrench tool fix"),
			("🔨", "hammer build tool"),
			("⚒️", "hammer pick tools"),
			("🛠️", "hammer wrench settings tools"),
			("⚙️", "gear cog settings"),
			("🧲", "magnet attract"),
			("🧪", "test tube science lab experiment"),
			("🧫", "petri dish biology"),
			("🧬", "dna genetics science"),
			("🔬", "microscope science lab"),
			("🔭", "telescope astronomy space"),
			("🩺", "stethoscope doctor medical"),
			("💊", "pill medicine health"),
			("🩹", "adhesive bandage"),
			("🛋️", "couch lamp lounge"),
			("🛏️", "bed sleep"),
			("🚪", "door entry"),
			("🪑", "chair seat"),
			("🎁", "wrapped gift present"),
			("🎀", "ribbon bow"),
			("🛍️", "shopping bags retail"),
			("🎒", "backpack school travel"),
			("💼", "briefcase work business office"),
			("👓", "glasses"),
			("🕶️", "sunglasses"),
			("👑", "crown royal king queen"),
			("🎓", "graduation cap education"),
			("✉️", "envelope mail email"),
			("📧", "e-mail inbox"),
			("📥", "inbox tray receive"),
			("📤", "outbox tray send"),
			("📦", "package box shipping"),
			("🏷️", "label tag"),
			("🔖", "bookmark save"),
			("📜", "scroll document"),
			("📄", "page facing up doc"),
			("📑", "bookmark tabs"),
			("📊", "bar chart analytics stats"),
			("📈", "chart increasing growth stonks"),
			("📉", "chart decreasing"),
			("🗒️", "spiral notepad notes"),
			("🗓️", "spiral calendar schedule"),
			("📆", "tear-off calendar date"),
			("📅", "calendar date schedule"),
			("🗂️", "card index dividers organize"),
			("🗃️", "card file box archive"),
			("🗄️", "file cabinet archive"),
			("📁", "file folder directory"),
			("📂", "open file folder"),
			("📰", "newspaper news press"),
			("📓", "notebook journal"),
			("📔", "notebook decorative"),
			("📒", "ledger notebook"),
			("📕", "closed book red"),
			("📗", "green book"),
			("📘", "blue book"),
			("📙", "orange book"),
			("📚", "books library study read"),
			("📖", "open book read"),
			("🔗", "link chain url"),
			("📎", "paperclip attach"),
			("📌", "pushpin pin"),
			("📍", "round pushpin location"),
			("✂️", "scissors cut"),
			("🖊️", "pen write"),
			("✏️", "pencil edit draw"),
			("🔍", "magnifying glass search left"),
			("🔎", "magnifying glass search right"),
			("🔐", "locked key security"),
			("🔒", "locked security private"),
			("🔓", "unlocked open"),
			("🔑", "key password access"),
			("🗝️", "old key"),
			("🛡️", "shield security protect")
		]) + make(.symbols, [
			("❤️", "red heart love"),
			("🧡", "orange heart"),
			("💛", "yellow heart"),
			("💚", "green heart"),
			("💙", "blue heart"),
			("💜", "purple heart"),
			("🖤", "black heart"),
			("🤍", "white heart"),
			("🤎", "brown heart"),
			("🩷", "pink heart"),
			("🩵", "light blue heart"),
			("💔", "broken heart"),
			("❤️‍🔥", "heart fire passion"),
			("💕", "two hearts love"),
			("💞", "revolving hearts"),
			("💓", "beating heart"),
			("💗", "growing heart"),
			("💖", "sparkling heart"),
			("💘", "heart arrow cupid"),
			("💝", "heart ribbon"),
			("💯", "hundred points score 100"),
			("💢", "anger symbol"),
			("💥", "collision boom bang"),
			("💫", "dizzy star"),
			("💬", "speech balloon chat message"),
			("💭", "thought balloon think"),
			("💤", "zzz sleep"),
			("🎵", "musical note song"),
			("🎶", "musical notes music"),
			("➕", "plus add"),
			("➖", "minus subtract"),
			("➗", "divide"),
			("✖️", "multiply x"),
			("♾️", "infinity loop forever"),
			("💲", "dollar sign money"),
			("‼️", "double exclamation"),
			("⁉️", "exclamation question"),
			("❓", "question mark help"),
			("❗", "exclamation mark alert"),
			("♻️", "recycling symbol green"),
			("⚜️", "fleur de lis"),
			("🔱", "trident emblem"),
			("✅", "check mark button done green"),
			("☑️", "check box done"),
			("✔️", "check mark ok"),
			("❌", "cross mark close error"),
			("⭕", "hollow red circle"),
			("🚫", "prohibited ban no"),
			("⚠️", "warning caution alert"),
			("🔔", "bell notification alert"),
			("🔕", "bell slash mute"),
			("🔴", "red circle dot"),
			("🟠", "orange circle dot"),
			("🟡", "yellow circle dot"),
			("🟢", "green circle dot"),
			("🔵", "blue circle dot"),
			("🟣", "purple circle dot"),
			("⚫", "black circle dot"),
			("⚪", "white circle dot"),
			("🟤", "brown circle dot"),
			("🟥", "red square"),
			("🟧", "orange square"),
			("🟨", "yellow square"),
			("🟩", "green square"),
			("🟦", "blue square"),
			("🟪", "purple square"),
			("🔶", "large orange diamond"),
			("🔷", "large blue diamond"),
			("🔺", "red triangle up"),
			("🔻", "red triangle down"),
			("💠", "diamond dot cute"),
			("🔘", "radio button"),
			("▪️", "black small square"),
			("▫️", "white small square"),
			("⬆️", "up arrow"),
			("⬇️", "down arrow"),
			("⬅️", "left arrow"),
			("➡️", "right arrow"),
			("🔄", "counterclockwise arrows refresh sync")
		]) + make(.flags, [
			("🏁", "checkered flag race finish"),
			("🚩", "triangular flag red"),
			("🎌", "crossed flags"),
			("🏴", "black flag"),
			("🏳️", "white flag"),
			("🏳️‍🌈", "rainbow flag pride"),
			("🏴‍☠️", "pirate flag"),
			("🇺🇸", "united states usa america flag"),
			("🇬🇧", "united kingdom uk britain flag"),
			("🇨🇦", "canada flag"),
			("🇦🇺", "australia flag"),
			("🇳🇿", "new zealand flag"),
			("🇮🇪", "ireland flag"),
			("🇫🇷", "france french flag"),
			("🇩🇪", "germany german flag"),
			("🇮🇹", "italy italian flag"),
			("🇪🇸", "spain spanish flag"),
			("🇵🇹", "portugal portuguese flag"),
			("🇳🇱", "netherlands dutch flag"),
			("🇧🇪", "belgium flag"),
			("🇨🇭", "switzerland swiss flag"),
			("🇦🇹", "austria flag"),
			("🇸🇪", "sweden swedish flag"),
			("🇳🇴", "norway norwegian flag"),
			("🇩🇰", "denmark danish flag"),
			("🇫🇮", "finland finnish flag"),
			("🇮🇸", "iceland flag"),
			("🇵🇱", "poland polish flag"),
			("🇨🇿", "czechia czech flag"),
			("🇬🇷", "greece greek flag"),
			("🇹🇷", "turkey turkish flag"),
			("🇺🇦", "ukraine ukrainian flag"),
			("🇯🇵", "japan japanese flag"),
			("🇰🇷", "south korea korean flag"),
			("🇨🇳", "china chinese flag"),
			("🇭🇰", "hong kong flag"),
			("🇹🇼", "taiwan flag"),
			("🇸🇬", "singapore flag"),
			("🇮🇳", "india indian flag"),
			("🇹🇭", "thailand thai flag"),
			("🇻🇳", "vietnam vietnamese flag"),
			("🇮🇩", "indonesia flag"),
			("🇲🇾", "malaysia flag"),
			("🇵🇭", "philippines flag"),
			("🇧🇷", "brazil brazilian flag"),
			("🇲🇽", "mexico mexican flag"),
			("🇦🇷", "argentina flag"),
			("🇨🇱", "chile flag"),
			("🇨🇴", "colombia flag"),
			("🇿🇦", "south africa flag"),
			("🇪🇬", "egypt flag"),
			("🇦🇪", "united arab emirates uae dubai flag"),
			("🇮🇱", "israel flag"),
			("🇪🇺", "european union eu europe flag")
		])
	}()
}

// MARK: - Popover Layout Metrics (1:1 Original Arc CustomInfoPickerConstants)

enum SidebarIconPickerLayout {
	static let popoverWidth: CGFloat = 272

	// Icon tab: 8x7 fixed grid matching Original Arc (`30x30` cells, `2pt` gap).
	// Width check: 8 * 30 + 7 * 2 = 254pt; 272 - 254 = 18pt (9pt horizontal margin per side).
	static let iconColumns: Int = ArcSpaceIconCatalog.columns
	static let iconRows: Int = ArcSpaceIconCatalog.rows
	static let iconCellSize: CGFloat = 30
	static let iconSpacing: CGFloat = 2
	static let iconGlyphSize: CGFloat = 15
	static let iconHorizontalPadding: CGFloat = 9
	static let iconGridWidth: CGFloat = CGFloat(iconColumns) * iconCellSize + CGFloat(iconColumns - 1) * iconSpacing
	static let iconGridHeight: CGFloat = CGFloat(iconRows) * iconCellSize + CGFloat(iconRows - 1) * iconSpacing

	// Emoji tab: 7-column scrollable grid with native AppKit hit-testing.
	// Width check: 7 * 34 + 6 * 2 = 250pt; 272 - 250 = 22pt (11pt horizontal margin per side).
	static let emojiColumns: Int = 7
	static let emojiCellSize: CGFloat = 34
	static let emojiSpacing: CGFloat = 2
	static let emojiScrollHeight: CGFloat = 214
	static let emojiGridWidth: CGFloat = CGFloat(emojiColumns) * emojiCellSize + CGFloat(emojiColumns - 1) * emojiSpacing
	static let emojiHorizontalInset: CGFloat = (popoverWidth - emojiGridWidth) * 0.5

	// Canonical popover heights for anchored hosts that lock card size.
	static let iconTabHeight: CGFloat = 274
	static let emojiTabHeight: CGFloat = 325
	static let emojiCategoryBarHeight: CGFloat = 37
	static let folderTintBarHeight: CGFloat = 39

	static func preferredSize(for tab: SidebarIconPickerTab, hasFolderTint: Bool) -> CGSize {
		let baseHeight = (tab == .emoji) ? emojiTabHeight : iconTabHeight
		return CGSize(width: popoverWidth, height: baseHeight + (hasFolderTint ? folderTintBarHeight : 0))
	}

	static func resolvedInitialTab(for selectedIcon: String) -> SidebarIconPickerTab {
		let current = selectedIcon.trimmingCharacters(in: .whitespacesAndNewlines)
		if current.isEmpty || SidebarIconPickerCatalog.isValidSystemSymbol(current) {
			return .icon
		}
		return .emoji
	}
}

struct SidebarIconPickerPopover: View {
	@Binding var selectedIcon: String
	var colorTintHex: Binding<String?>?
	var showsReset: Bool = false
	var resetLabel: String = "Reset"
	var theme: SpaceTheme = .default
	var isDarkSurfaceOverride: Bool? = nil
	var onSelect: (String) -> Void
	var onReset: (() -> Void)?
	var onTintChange: ((String?) -> Void)?
	var onPreferredSizeChange: ((CGSize) -> Void)?

	@Environment(\.colorScheme) private var environmentColorScheme
	@State private var activeTab: SidebarIconPickerTab
	@State private var searchQuery = ""
	@State private var activeEmojiCategory: SidebarEmojiCategory = .smileys
	@State private var emojiScrollTarget: SidebarEmojiCategory?
	@State private var emojiScrollRequestID: Int = 0

	init(
		selectedIcon: Binding<String>,
		colorTintHex: Binding<String?>? = nil,
		showsReset: Bool = false,
		resetLabel: String = "Reset",
		theme: SpaceTheme = .default,
		isDarkSurfaceOverride: Bool? = nil,
		initialTab: SidebarIconPickerTab? = nil,
		onSelect: @escaping (String) -> Void,
		onReset: (() -> Void)? = nil,
		onTintChange: ((String?) -> Void)? = nil,
		onPreferredSizeChange: ((CGSize) -> Void)? = nil
	) {
		self._selectedIcon = selectedIcon
		self.colorTintHex = colorTintHex
		self.showsReset = showsReset
		self.resetLabel = resetLabel
		self.theme = theme
		self.isDarkSurfaceOverride = isDarkSurfaceOverride
		self.onSelect = onSelect
		self.onReset = onReset
		self.onTintChange = onTintChange
		self.onPreferredSizeChange = onPreferredSizeChange

		let resolvedInitial = initialTab ?? SidebarIconPickerLayout.resolvedInitialTab(for: selectedIcon.wrappedValue)
		self._activeTab = State(initialValue: resolvedInitial)
	}

	private var isDarkSurface: Bool {
		if let isDarkSurfaceOverride {
			return isDarkSurfaceOverride
		}
		return SidebarPopoverAppearance.isDark(for: theme, systemColorScheme: environmentColorScheme)
	}

	private var trimmedQuery: String {
		searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private var filteredEmojis: [SidebarEmojiEntry] {
		SidebarIconPickerCatalog.searchEmojis(query: searchQuery)
	}

	var body: some View {
		VStack(spacing: 0) {
			headerBar
				.padding(.top, 10)
				.padding(.horizontal, 10)
				.padding(.bottom, 8)

			if activeTab == .emoji {
				emojiSearchBar
					.padding(.horizontal, 10)
					.padding(.bottom, 6)
				emojiGridBody
			} else {
				iconGridBody
			}

			if let colorTintHex {
				Divider()
					.opacity(0.6)
				folderTintBar(selection: colorTintHex)
					.padding(.horizontal, 10)
					.padding(.vertical, 8)
			}
		}
		.frame(width: SidebarIconPickerLayout.popoverWidth)
		.onValueChange(of: activeTab) { newTab in
			onPreferredSizeChange?(
				SidebarIconPickerLayout.preferredSize(for: newTab, hasFolderTint: colorTintHex != nil)
			)
		}
	}

	private var headerBar: some View {
		ZStack {
			Picker("", selection: $activeTab) {
				ForEach(SidebarIconPickerTab.allCases, id: \.self) { tab in
					Text(tab.title).tag(tab)
				}
			}
			.pickerStyle(.segmented)
			.labelsHidden()
			.controlSize(.regular)
			.frame(width: 132)

			if showsReset {
				HStack {
					Spacer()
					Button(resetLabel) {
						selectedIcon = ""
						onReset?()
					}
					.buttonStyle(.plain)
					.focusable(false)
					.font(.system(size: 11.5, weight: .medium))
					.foregroundColor(.secondary)
					.help("Reset Icon")
				}
			}
		}
		.frame(height: 22)
	}

	private var iconGridBody: some View {
		ArcIconPickerGridRepresentable(
			entries: ArcSpaceIconCatalog.all,
			selectedToken: ArcSpaceIconCatalog.canonicalToken(for: selectedIcon),
			isDarkSurface: isDarkSurface,
			onSelect: { token in
				selectedIcon = token
				onSelect(token)
			}
		)
		.frame(
			width: SidebarIconPickerLayout.iconGridWidth,
			height: SidebarIconPickerLayout.iconGridHeight
		)
		.padding(.horizontal, SidebarIconPickerLayout.iconHorizontalPadding)
		.padding(.top, 2)
		.padding(.bottom, 10)
	}

	private var emojiSearchBar: some View {
		HStack(spacing: 6) {
			Image(systemName: "magnifyingglass")
				.font(.system(size: 12, weight: .medium))
				.foregroundColor(.secondary)

			TextField("Search", text: $searchQuery)
				.textFieldStyle(.plain)
				.font(.system(size: 12.5))
				.onSubmit {
					commitTopEmojiSearchResult()
				}

			if !searchQuery.isEmpty {
				Button {
					searchQuery = ""
				} label: {
					Image(systemName: "xmark.circle.fill")
						.font(.system(size: 11.5))
						.foregroundColor(.secondary.opacity(0.8))
				}
				.buttonStyle(.plain)
				.focusable(false)
				.accessibilityLabel(Text("Clear Search"))
			}
		}
		.padding(.horizontal, 8)
		.frame(height: 28)
		.background(
			RoundedRectangle(cornerRadius: 7, style: .continuous)
				.fill(isDarkSurface ? Color.black.opacity(0.30) : Color.black.opacity(0.06))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 7, style: .continuous)
				.strokeBorder(Color.primary.opacity(isDarkSurface ? 0.10 : 0.08), lineWidth: 0.5)
		)
	}

	private var emojiGridBody: some View {
		let scrollHeight = trimmedQuery.isEmpty
			? SidebarIconPickerLayout.emojiScrollHeight
			: (SidebarIconPickerLayout.emojiScrollHeight + SidebarIconPickerLayout.emojiCategoryBarHeight)
		return VStack(spacing: 0) {
			if !trimmedQuery.isEmpty && filteredEmojis.isEmpty {
				VStack(spacing: 6) {
					Image(systemName: "magnifyingglass")
						.font(.system(size: 18, weight: .regular))
						.foregroundColor(.secondary.opacity(0.6))
					Text("No matching emojis")
						.font(.system(size: 12))
						.foregroundColor(.secondary)
				}
				.frame(maxWidth: .infinity)
				.frame(height: scrollHeight)
			} else {
				ArcEmojiPickerGridRepresentable(
					sections: emojiSections,
					selectedEmoji: selectedIcon,
					isDarkSurface: isDarkSurface,
					scrollTargetCategory: emojiScrollTarget,
					scrollRequestID: emojiScrollRequestID,
					onVisibleCategoryChange: { category in
						if activeEmojiCategory != category {
							activeEmojiCategory = category
						}
					},
					onSelect: { emoji in
						selectedIcon = emoji
						onSelect(emoji)
					}
				)
				.frame(
					width: SidebarIconPickerLayout.popoverWidth,
					height: scrollHeight
				)
			}

			if trimmedQuery.isEmpty {
				Divider()
					.opacity(0.6)
				HStack(spacing: 2) {
					ForEach(SidebarEmojiCategory.allCases) { category in
						let isActive = activeEmojiCategory == category
						Button {
							activeEmojiCategory = category
							emojiScrollTarget = category
							emojiScrollRequestID += 1
						} label: {
							Image(systemName: category.barSymbol)
								.font(.system(size: 13, weight: isActive ? .semibold : .regular))
								.foregroundColor(
									isActive
										? Color.primary
										: Color.secondary.opacity(0.85)
								)
								.frame(maxWidth: .infinity)
								.frame(height: 26)
								.background(
									RoundedRectangle(cornerRadius: 6, style: .continuous)
										.fill(
											isActive
												? Color.primary.opacity(isDarkSurface ? 0.14 : 0.09)
												: Color.clear
										)
								)
								.contentShape(Rectangle())
						}
						.buttonStyle(.plain)
						.focusable(false)
						.help(category.title)
						.accessibilityLabel(Text(category.title))
					}
				}
				.padding(.horizontal, 8)
				.padding(.vertical, 5)
			}
		}
	}

	private var emojiSections: [ArcEmojiGridSection] {
		if trimmedQuery.isEmpty {
			return SidebarEmojiCategory.allCases.map { category in
				ArcEmojiGridSection(
					category: category,
					title: category == .smileys ? nil : category.title,
					emojis: SidebarIconPickerCatalog.emojis(in: category).map(\.emoji)
				)
			}
		}
		return [
			ArcEmojiGridSection(
				category: .smileys,
				title: nil,
				emojis: filteredEmojis.map(\.emoji)
			)
		]
	}

	private func folderTintBar(selection: Binding<String?>) -> some View {
		HStack(spacing: 8) {
			Text("Color")
				.font(.system(size: 11.5, weight: .medium))
				.foregroundColor(.secondary)

			Spacer(minLength: 4)

			HStack(spacing: 7) {
				ForEach(Array(SidebarAppearance.folderColorHexPresets.enumerated()), id: \.offset) { _, hex in
					let isSelected = selection.wrappedValue?.lowercased() == hex?.lowercased()
					Button {
						selection.wrappedValue = hex
						onTintChange?(hex)
					} label: {
						ZStack {
							Circle()
								.fill(
									hex.flatMap { SidebarAppearance.color(fromHex: $0) }.map { Color(nsColor: $0) }
										?? Color.secondary.opacity(0.45)
								)
								.frame(width: 16, height: 16)
							if isSelected {
								Circle()
									.strokeBorder(Color.primary, lineWidth: 1.75)
									.frame(width: 21, height: 21)
							}
						}
						.frame(width: 22, height: 22)
						.contentShape(Circle())
					}
					.buttonStyle(.plain)
					.focusable(false)
					.help(hex == nil ? "Default Color" : "Tint Color")
				}
			}
		}
	}

	private func commitTopEmojiSearchResult() {
		guard !trimmedQuery.isEmpty, let first = filteredEmojis.first else { return }
		selectedIcon = first.emoji
		onSelect(first.emoji)
	}
}

// MARK: - Native AppKit 8x7 Space Icon Grid (1:1 Pixel-Exact Hover & Click Tracking)

private struct ArcIconPickerGridRepresentable: NSViewRepresentable {
	let entries: [ArcSpaceIconCatalog.Entry]
	let selectedToken: String
	let isDarkSurface: Bool
	let onSelect: (String) -> Void

	func makeNSView(context: Context) -> ArcIconPickerGridNSView {
		let view = ArcIconPickerGridNSView(frame: CGRect(
			x: 0,
			y: 0,
			width: SidebarIconPickerLayout.iconGridWidth,
			height: SidebarIconPickerLayout.iconGridHeight
		))
		view.entries = entries
		view.selectedToken = selectedToken
		view.isDarkSurface = isDarkSurface
		view.onSelect = onSelect
		return view
	}

	func updateNSView(_ nsView: ArcIconPickerGridNSView, context: Context) {
		nsView.entries = entries
		nsView.selectedToken = selectedToken
		nsView.isDarkSurface = isDarkSurface
		nsView.onSelect = onSelect
		nsView.needsDisplay = true
	}
}

/// Flipped AppKit grid view that owns drawing, hover tracking, and click hit-testing from
/// the exact same cell geometry so cursor coordinates and hover highlights never drift
/// inside macOS `NSPopover` containers.
private final class ArcIconPickerGridNSView: NSView {
	var entries: [ArcSpaceIconCatalog.Entry] = [] {
		didSet {
			if entries != oldValue {
				needsDisplay = true
			}
		}
	}
	var selectedToken: String = "" {
		didSet {
			if selectedToken != oldValue {
				needsDisplay = true
			}
		}
	}
	var isDarkSurface: Bool = false {
		didSet {
			if isDarkSurface != oldValue {
				needsDisplay = true
			}
		}
	}
	var onSelect: ((String) -> Void)?

	private var hoveredIndex: Int? {
		didSet {
			if hoveredIndex != oldValue {
				updateToolTipForHoveredIndex()
				needsDisplay = true
			}
		}
	}
	private var pressedIndex: Int? {
		didSet {
			if pressedIndex != oldValue {
				needsDisplay = true
			}
		}
	}
	private var trackingArea: NSTrackingArea?

	override var isFlipped: Bool { true }

	override var intrinsicContentSize: NSSize {
		NSSize(
			width: SidebarIconPickerLayout.iconGridWidth,
			height: SidebarIconPickerLayout.iconGridHeight
		)
	}

	override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
		true
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		refreshHoverFromCurrentPointer()
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let existing = trackingArea {
			removeTrackingArea(existing)
		}
		let area = NSTrackingArea(
			rect: .zero,
			options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		trackingArea = area
		refreshHoverFromCurrentPointer()
	}

	override func mouseEntered(with event: NSEvent) {
		updateHover(with: event)
	}

	override func mouseMoved(with event: NSEvent) {
		updateHover(with: event)
	}

	override func mouseExited(with event: NSEvent) {
		hoveredIndex = nil
	}

	override func mouseDown(with event: NSEvent) {
		let point = convert(event.locationInWindow, from: nil)
		let index = iconIndex(at: point)
		pressedIndex = index
		hoveredIndex = index
	}

	override func mouseDragged(with event: NSEvent) {
		updateHover(with: event)
	}

	override func mouseUp(with event: NSEvent) {
		let point = convert(event.locationInWindow, from: nil)
		let releaseIndex = iconIndex(at: point)
		let startedIndex = pressedIndex
		pressedIndex = nil
		hoveredIndex = releaseIndex

		guard let target = releaseIndex, target == startedIndex, entries.indices.contains(target) else {
			return
		}
		onSelect?(entries[target].token)
	}

	private func updateHover(with event: NSEvent) {
		let point = convert(event.locationInWindow, from: nil)
		hoveredIndex = iconIndex(at: point)
	}

	private func refreshHoverFromCurrentPointer() {
		guard let window else {
			hoveredIndex = nil
			return
		}
		let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
		hoveredIndex = iconIndex(at: point)
	}

	private func updateToolTipForHoveredIndex() {
		if let idx = hoveredIndex, entries.indices.contains(idx) {
			toolTip = entries[idx].title
		} else {
			toolTip = nil
		}
	}

	private func cellRect(at index: Int) -> CGRect {
		let cols = SidebarIconPickerLayout.iconColumns
		let cell = SidebarIconPickerLayout.iconCellSize
		let gap = SidebarIconPickerLayout.iconSpacing
		let row = index / cols
		let col = index % cols
		return CGRect(
			x: CGFloat(col) * (cell + gap),
			y: CGFloat(row) * (cell + gap),
			width: cell,
			height: cell
		)
	}

	private func iconIndex(at point: CGPoint) -> Int? {
		guard bounds.contains(point) else { return nil }
		let cols = SidebarIconPickerLayout.iconColumns
		let cell = SidebarIconPickerLayout.iconCellSize
		let gap = SidebarIconPickerLayout.iconSpacing
		let stride = cell + gap

		let col = Int(floor(point.x / stride))
		let row = Int(floor(point.y / stride))
		guard col >= 0, col < cols, row >= 0 else { return nil }

		let index = row * cols + col
		guard entries.indices.contains(index) else { return nil }
		return cellRect(at: index).contains(point) ? index : nil
	}

	override func draw(_ dirtyRect: NSRect) {
		guard let ctx = NSGraphicsContext.current?.cgContext else { return }

		let selectedFill: CGColor = isDarkSurface
			? NSColor.white.withAlphaComponent(0.24).cgColor
			: NSColor.black.withAlphaComponent(0.14).cgColor
		let hoverFill: CGColor = isDarkSurface
			? NSColor.white.withAlphaComponent(0.14).cgColor
			: NSColor.black.withAlphaComponent(0.08).cgColor
		let pressedFill: CGColor = isDarkSurface
			? NSColor.white.withAlphaComponent(0.20).cgColor
			: NSColor.black.withAlphaComponent(0.12).cgColor

		let activeGlyphColor: CGColor = isDarkSurface
			? NSColor.white.withAlphaComponent(0.96).cgColor
			: NSColor.black.withAlphaComponent(0.88).cgColor
		let idleGlyphColor: CGColor = isDarkSurface
			? NSColor.white.withAlphaComponent(0.86).cgColor
			: NSColor.black.withAlphaComponent(0.72).cgColor

		let glyphSize = SidebarIconPickerLayout.iconGlyphSize

		for (index, entry) in entries.enumerated() {
			let rect = cellRect(at: index)
			guard rect.intersects(dirtyRect) else { continue }

			let isSelected = !selectedToken.isEmpty && entry.token == selectedToken
			let isHovered = hoveredIndex == index
			let isPressed = pressedIndex == index && isHovered

			let fillColor: CGColor?
			if isSelected {
				fillColor = selectedFill
			} else if isPressed {
				fillColor = pressedFill
			} else if isHovered {
				fillColor = hoverFill
			} else {
				fillColor = nil
			}

			if let fillColor {
				let bgPath = CGPath(roundedRect: rect, cornerWidth: 6, cornerHeight: 6, transform: nil)
				ctx.setFillColor(fillColor)
				ctx.addPath(bgPath)
				ctx.fillPath()
			}

			let glyphRect = CGRect(
				x: rect.midX - glyphSize * 0.5,
				y: rect.midY - glyphSize * 0.5,
				width: glyphSize,
				height: glyphSize
			)
			ArcSpaceIconGlyphRenderer.draw(
				iconName: entry.token,
				in: ctx,
				rect: glyphRect,
				fillColor: (isSelected || isHovered) ? activeGlyphColor : idleGlyphColor
			)
		}
	}
}

// MARK: - Native AppKit Scrollable Emoji Grid (1:1 Pixel-Exact Hover & Click Tracking)

private struct ArcEmojiGridSection: Equatable {
	let category: SidebarEmojiCategory
	let title: String?
	let emojis: [String]
}

private struct ArcEmojiPickerGridRepresentable: NSViewRepresentable {
	let sections: [ArcEmojiGridSection]
	let selectedEmoji: String
	let isDarkSurface: Bool
	let scrollTargetCategory: SidebarEmojiCategory?
	let scrollRequestID: Int
	let onVisibleCategoryChange: (SidebarEmojiCategory) -> Void
	let onSelect: (String) -> Void

	func makeCoordinator() -> Coordinator {
		Coordinator()
	}

	func makeNSView(context: Context) -> NSScrollView {
		let scrollView = NSScrollView(frame: CGRect(
			x: 0,
			y: 0,
			width: SidebarIconPickerLayout.popoverWidth,
			height: SidebarIconPickerLayout.emojiScrollHeight
		))
		scrollView.drawsBackground = false
		scrollView.hasVerticalScroller = true
		scrollView.hasHorizontalScroller = false
		scrollView.autohidesScrollers = true
		scrollView.scrollerStyle = .overlay
		scrollView.contentView.postsBoundsChangedNotifications = true

		let documentView = ArcEmojiGridDocumentNSView(frame: scrollView.bounds)
		documentView.isDarkSurface = isDarkSurface
		documentView.selectedEmoji = selectedEmoji
		documentView.onSelect = onSelect
		documentView.updateSections(sections, viewportWidth: SidebarIconPickerLayout.popoverWidth)
		scrollView.documentView = documentView

		context.coordinator.attach(
			scrollView: scrollView,
			documentView: documentView,
			onVisibleCategoryChange: onVisibleCategoryChange
		)
		return scrollView
	}

	func updateNSView(_ scrollView: NSScrollView, context: Context) {
		guard let documentView = scrollView.documentView as? ArcEmojiGridDocumentNSView else { return }
		context.coordinator.onVisibleCategoryChange = onVisibleCategoryChange
		documentView.isDarkSurface = isDarkSurface
		documentView.selectedEmoji = selectedEmoji
		documentView.onSelect = onSelect
		documentView.updateSections(sections, viewportWidth: SidebarIconPickerLayout.popoverWidth)

		if context.coordinator.lastHandledScrollRequestID != scrollRequestID {
			context.coordinator.lastHandledScrollRequestID = scrollRequestID
			if let category = scrollTargetCategory,
			   let targetY = documentView.sectionTopY(for: category) {
				let maxScrollY = max(0, documentView.frame.height - scrollView.contentView.bounds.height)
				let clampedY = min(max(0, targetY), maxScrollY)
				scrollView.contentView.scroll(to: CGPoint(x: 0, y: clampedY))
				scrollView.reflectScrolledClipView(scrollView.contentView)
				documentView.refreshHoverFromCurrentPointer()
			}
		}
	}

	final class Coordinator: NSObject {
		private weak var scrollView: NSScrollView?
		private weak var documentView: ArcEmojiGridDocumentNSView?
		var onVisibleCategoryChange: ((SidebarEmojiCategory) -> Void)?
		var lastHandledScrollRequestID: Int = 0
		private var observer: NSObjectProtocol?

		func attach(
			scrollView: NSScrollView,
			documentView: ArcEmojiGridDocumentNSView,
			onVisibleCategoryChange: @escaping (SidebarEmojiCategory) -> Void
		) {
			self.scrollView = scrollView
			self.documentView = documentView
			self.onVisibleCategoryChange = onVisibleCategoryChange
			observer = NotificationCenter.default.addObserver(
				forName: NSView.boundsDidChangeNotification,
				object: scrollView.contentView,
				queue: .main
			) { [weak self] _ in
				self?.handleClipBoundsChanged()
			}
		}

		deinit {
			if let observer {
				NotificationCenter.default.removeObserver(observer)
			}
		}

		private func handleClipBoundsChanged() {
			guard let scrollView, let documentView else { return }
			documentView.refreshHoverFromCurrentPointer()
			let topY = scrollView.contentView.bounds.minY + 12
			if let category = documentView.category(atY: topY) {
				onVisibleCategoryChange?(category)
			}
		}
	}
}

private final class ArcEmojiGridDocumentNSView: NSView {
	private struct HeaderLayout {
		let category: SidebarEmojiCategory
		let title: String
		let rect: CGRect
		let sectionTopY: CGFloat
	}

	private struct CellLayout {
		let emoji: String
		let rect: CGRect
	}

	private var sections: [ArcEmojiGridSection] = []
	private var headerLayouts: [HeaderLayout] = []
	private var sectionRanges: [(category: SidebarEmojiCategory, minY: CGFloat, maxY: CGFloat)] = []
	private var cellLayouts: [CellLayout] = []

	var selectedEmoji: String = "" {
		didSet {
			if selectedEmoji != oldValue {
				needsDisplay = true
			}
		}
	}
	var isDarkSurface: Bool = false {
		didSet {
			if isDarkSurface != oldValue {
				needsDisplay = true
			}
		}
	}
	var onSelect: ((String) -> Void)?

	private var hoveredCellIndex: Int? {
		didSet {
			if hoveredCellIndex != oldValue {
				needsDisplay = true
			}
		}
	}
	private var pressedCellIndex: Int? {
		didSet {
			if pressedCellIndex != oldValue {
				needsDisplay = true
			}
		}
	}
	private var trackingArea: NSTrackingArea?

	override var isFlipped: Bool { true }

	override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
		true
	}

	func updateSections(_ newSections: [ArcEmojiGridSection], viewportWidth: CGFloat) {
		guard newSections != sections || abs(frame.width - viewportWidth) > 0.5 else { return }
		sections = newSections
		rebuildLayout(viewportWidth: viewportWidth)
		refreshHoverFromCurrentPointer()
		needsDisplay = true
	}

	func sectionTopY(for category: SidebarEmojiCategory) -> CGFloat? {
		sectionRanges.first(where: { $0.category == category })?.minY
	}

	func category(atY y: CGFloat) -> SidebarEmojiCategory? {
		for range in sectionRanges {
			if y >= range.minY && y < range.maxY {
				return range.category
			}
		}
		return sectionRanges.last?.category
	}

	override func updateTrackingAreas() {
		super.updateTrackingAreas()
		if let existing = trackingArea {
			removeTrackingArea(existing)
		}
		let area = NSTrackingArea(
			rect: .zero,
			options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
			owner: self,
			userInfo: nil
		)
		addTrackingArea(area)
		trackingArea = area
		refreshHoverFromCurrentPointer()
	}

	override func mouseEntered(with event: NSEvent) {
		updateHover(with: event)
	}

	override func mouseMoved(with event: NSEvent) {
		updateHover(with: event)
	}

	override func mouseExited(with event: NSEvent) {
		hoveredCellIndex = nil
	}

	override func mouseDown(with event: NSEvent) {
		let point = convert(event.locationInWindow, from: nil)
		let idx = cellIndex(at: point)
		pressedCellIndex = idx
		hoveredCellIndex = idx
	}

	override func mouseDragged(with event: NSEvent) {
		updateHover(with: event)
	}

	override func mouseUp(with event: NSEvent) {
		let point = convert(event.locationInWindow, from: nil)
		let releaseIdx = cellIndex(at: point)
		let startedIdx = pressedCellIndex
		pressedCellIndex = nil
		hoveredCellIndex = releaseIdx

		guard let target = releaseIdx, target == startedIdx, cellLayouts.indices.contains(target) else {
			return
		}
		onSelect?(cellLayouts[target].emoji)
	}

	func refreshHoverFromCurrentPointer() {
		guard let window else {
			hoveredCellIndex = nil
			return
		}
		let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
		guard visibleRect.contains(point) else {
			hoveredCellIndex = nil
			return
		}
		hoveredCellIndex = cellIndex(at: point)
	}

	private func updateHover(with event: NSEvent) {
		let point = convert(event.locationInWindow, from: nil)
		guard visibleRect.contains(point) else {
			hoveredCellIndex = nil
			return
		}
		hoveredCellIndex = cellIndex(at: point)
	}

	private func rebuildLayout(viewportWidth: CGFloat) {
		headerLayouts.removeAll(keepingCapacity: true)
		sectionRanges.removeAll(keepingCapacity: true)
		cellLayouts.removeAll(keepingCapacity: true)

		let cols = SidebarIconPickerLayout.emojiColumns
		let cell = SidebarIconPickerLayout.emojiCellSize
		let gap = SidebarIconPickerLayout.emojiSpacing
		let originX = SidebarIconPickerLayout.emojiHorizontalInset

		var y: CGFloat = 4
		for section in sections {
			let startY = y
			if let title = section.title {
				y += 4
				let headerRect = CGRect(x: originX + 2, y: y, width: viewportWidth - originX * 2, height: 18)
				headerLayouts.append(HeaderLayout(category: section.category, title: title, rect: headerRect, sectionTopY: startY))
				y += 22
			}
			for (idx, emoji) in section.emojis.enumerated() {
				let row = idx / cols
				let col = idx % cols
				let rect = CGRect(
					x: originX + CGFloat(col) * (cell + gap),
					y: y + CGFloat(row) * (cell + gap),
					width: cell,
					height: cell
				)
				cellLayouts.append(CellLayout(emoji: emoji, rect: rect))
			}
			let rowCount = (section.emojis.count + cols - 1) / cols
			if rowCount > 0 {
				y += CGFloat(rowCount) * cell + CGFloat(max(0, rowCount - 1)) * gap + 6
			}
			sectionRanges.append((category: section.category, minY: startY, maxY: y))
		}
		y += 4
		frame = CGRect(x: 0, y: 0, width: viewportWidth, height: max(y, SidebarIconPickerLayout.emojiScrollHeight))
	}

	private func cellIndex(at point: CGPoint) -> Int? {
		for (index, cell) in cellLayouts.enumerated() where cell.rect.contains(point) {
			return index
		}
		return nil
	}

	override func draw(_ dirtyRect: NSRect) {
		guard let ctx = NSGraphicsContext.current?.cgContext else { return }

		let headerColor = isDarkSurface
			? NSColor.white.withAlphaComponent(0.55)
			: NSColor.black.withAlphaComponent(0.50)
		let headerAttrs: [NSAttributedString.Key: Any] = [
			.font: NSFont.systemFont(ofSize: 11, weight: .semibold),
			.foregroundColor: headerColor,
		]
		for header in headerLayouts where header.rect.intersects(dirtyRect) {
			(header.title as NSString).draw(in: header.rect, withAttributes: headerAttrs)
		}

		let selectedFill: CGColor = NSColor.controlAccentColor.withAlphaComponent(0.24).cgColor
		let hoverFill: CGColor = isDarkSurface
			? NSColor.white.withAlphaComponent(0.14).cgColor
			: NSColor.black.withAlphaComponent(0.08).cgColor
		let pressedFill: CGColor = isDarkSurface
			? NSColor.white.withAlphaComponent(0.20).cgColor
			: NSColor.black.withAlphaComponent(0.12).cgColor

		let emojiFont = NSFont.systemFont(ofSize: 21)
		let emojiAttrs: [NSAttributedString.Key: Any] = [.font: emojiFont]

		for (index, cell) in cellLayouts.enumerated() where cell.rect.intersects(dirtyRect) {
			let isSelected = !selectedEmoji.isEmpty && cell.emoji == selectedEmoji
			let isHovered = hoveredCellIndex == index
			let isPressed = pressedCellIndex == index && isHovered

			let bgColor: CGColor?
			if isSelected {
				bgColor = selectedFill
			} else if isPressed {
				bgColor = pressedFill
			} else if isHovered {
				bgColor = hoverFill
			} else {
				bgColor = nil
			}

			if let bgColor {
				let path = CGPath(roundedRect: cell.rect, cornerWidth: 7, cornerHeight: 7, transform: nil)
				ctx.setFillColor(bgColor)
				ctx.addPath(path)
				ctx.fillPath()
			}

			let str = cell.emoji as NSString
			let sz = str.size(withAttributes: emojiAttrs)
			let drawPoint = CGPoint(
				x: cell.rect.midX - sz.width * 0.5,
				y: cell.rect.midY - sz.height * 0.5
			)
			str.draw(at: drawPoint, withAttributes: emojiAttrs)
		}
	}
}
