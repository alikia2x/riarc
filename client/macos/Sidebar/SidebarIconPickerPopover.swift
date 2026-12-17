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
	case productivity
	case tech
	case communication
	case media
	case nature
	case travel
	case lifestyle

	var id: String { rawValue }

	var title: String {
		switch self {
		case .featured: return "Featured"
		case .productivity: return "Work & Organization"
		case .tech: return "Code & Tech"
		case .communication: return "Communication"
		case .media: return "Media & Design"
		case .nature: return "Nature & Weather"
		case .travel: return "Travel & Places"
		case .lifestyle: return "Objects & Lifestyle"
		}
	}

	var barSymbol: String {
		switch self {
		case .featured: return "star"
		case .productivity: return "briefcase"
		case .tech: return "terminal"
		case .communication: return "bubble.left"
		case .media: return "paintpalette"
		case .nature: return "leaf"
		case .travel: return "airplane"
		case .lifestyle: return "gift"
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
		guard !name.isEmpty else { return false }
		if ArcCustomSpaceIcon(rawValue: name) != nil {
			return true
		}
		return NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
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

		// Direct lookup of any valid macOS SF Symbol name.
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

		for entry in validatedSymbols {
			if seen.contains(entry.name) { continue }
			let normalizedName = entry.name.replacingOccurrences(of: ".", with: " ")
			let haystack = "\(entry.name) \(normalizedName) \(entry.keywords) \(entry.category.title.lowercased())"
			if tokens.allSatisfy({ haystack.contains($0) }) {
				seen.insert(entry.name)
				results.append(entry)
			}
		}
		return results
	}

	static func emojis(in category: SidebarEmojiCategory) -> [SidebarEmojiEntry] {
		emojisByCategory[category] ?? []
	}

	static func symbols(in category: SidebarSymbolCategory) -> [SidebarSymbolEntry] {
		symbolsByCategory[category] ?? []
	}

	private static let emojisByCategory: [SidebarEmojiCategory: [SidebarEmojiEntry]] = {
		Dictionary(grouping: allEmojis, by: \.category)
	}()

	private static let symbolsByCategory: [SidebarSymbolCategory: [SidebarSymbolEntry]] = {
		Dictionary(grouping: validatedSymbols, by: \.category)
	}()

	static let validatedSymbols: [SidebarSymbolEntry] = {
		var seen = Set<String>()
		return rawSymbols.filter { entry in
			guard !seen.contains(entry.name), isValidSystemSymbol(entry.name) else { return false }
			seen.insert(entry.name)
			return true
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

	private static let rawSymbols: [SidebarSymbolEntry] = {
		func make(_ category: SidebarSymbolCategory, _ pairs: [(String, String)]) -> [SidebarSymbolEntry] {
			pairs.map { SidebarSymbolEntry(name: $0.0, keywords: $0.1, category: category) }
		}
		return make(.featured, [
			// Row 1 - Exact 8x7 original macOS Arc solid Space icon set
			("star.fill", "star favorite featured"),
			("bookmark.fill", "bookmark save read later"),
			("heart.fill", "heart love favorite personal"),
			("flag.fill", "flag goal milestone mark"),
			("bolt.fill", "bolt lightning fast power energy"),
			("triangle.fill", "triangle shape delta"),
			("asterisk", "asterisk star wild"),
			("bell.fill", "bell notify alert"),
			// Row 2
			("lightbulb.fill", "idea lightbulb insight creative"),
			("arc.shapes", "shapes geometry design creative triangle circle"),
			("square.grid.2x2.fill", "grid apps dashboard workspace"),
			("circle.grid.3x3.fill", "dots grid keypad apps"),
			("square.stack.3d.up.fill", "layers stack design"),
			("arc.database", "database storage sql server coins"),
			("square.stack.fill", "stack inbox cards collection"),
			("square.filled.on.square", "copy tabs stack overlap duplicate"),
			// Row 3
			("folder.fill", "folder directory files"),
			("tray.fill", "tray inbox box"),
			("calendar", "calendar schedule date event"),
			("envelope.fill", "mail email inbox message"),
			("checkmark.square.fill", "checkbox todo task done"),
			("doc.fill", "document file page note"),
			("book.fill", "book read library study"),
			("ellipsis.bubble.fill", "message chat bubble sms"),
			// Row 4
			("person.2.fill", "people team group social"),
			("terminal.fill", "terminal code shell cli dev"),
			("wrench.and.screwdriver.fill", "tools settings build fix dev"),
			("square.fill", "square block shape"),
			("oval.portrait.fill", "oval egg shape"),
			("circle.fill", "circle dot shape"),
			("moon.fill", "moon night dark sleep"),
			("sun.max.fill", "sun day light bright"),
			// Row 5
			("arc.planet", "planet saturn space explore universe"),
			("leaf.fill", "leaf nature eco plant"),
			("cloud.fill", "cloud sync weather sky"),
			("pawprint.fill", "paw pet animal dog cat"),
			("basket.fill", "basket bag shop store shopping"),
			("gift.fill", "gift present reward"),
			("bed.double.fill", "bed sleep home rest"),
			("fork.knife", "food dining restaurant eat"),
			// Row 6
			("dumbbell.fill", "gym fitness workout health"),
			("airplane", "airplane travel flight trip"),
			("arc.music", "music song audio melody notes fun"),
			("paintpalette.fill", "art design paint color creative"),
			("video.fill", "video camera movie call"),
			("bandage.fill", "health medical bandage"),
			("arc.code", "code html programming brackets dev"),
			("baseball.fill", "baseball sports ball"),
			// Row 7
			("cloud", "cloud outline sky"),
			("map.fill", "map location travel guide"),
			("arc.campfire", "campfire fire outdoor camp flame"),
			("arc.pizza", "pizza food slice lunch"),
			("arc.skull", "skull pirate spooky game"),
			("scroll.fill", "scroll receipt notes document"),
			("hand.thumbsup.fill", "thumbs up like approve"),
			("tram.fill", "train transit subway commute")
		]) + make(.productivity, [
			("sparkles", "sparkles magic ai default"),
			("briefcase.fill", "briefcase work job business"),
			("globe", "globe web internet world"),
			("bag.fill", "bag shop store shopping"),
			("flame.fill", "flame fire hot trending"),
			("music.note", "music single note audio"),
			("chevron.left.forwardslash.chevron.right", "code slash html programming"),
			("archivebox.fill", "archive storage box"),
			("tray.2.fill", "trays inbox organize"),
			("folder.badge.plus", "new folder"),
			("doc.text.fill", "text document article"),
			("doc.richtext.fill", "rich document layout"),
			("doc.on.doc.fill", "documents copy"),
			("note.text", "note memo"),
			("list.bullet", "list tasks outline"),
			("list.bullet.clipboard.fill", "clipboard checklist"),
			("checklist", "checklist tasks todo"),
			("checkmark.circle.fill", "done complete verified"),
			("pin.fill", "pin tack important"),
			("paperclip", "attach clip"),
			("link", "link url chain"),
			("tag.fill", "tag label price"),
			("clock.fill", "clock time schedule"),
			("alarm.fill", "alarm wake timer"),
			("timer", "timer stopwatch"),
			("hourglass", "hourglass wait time"),
			("chart.bar.fill", "bar chart metrics"),
			("chart.line.uptrend.xyaxis", "growth chart stocks"),
			("tablecells.fill", "spreadsheet table grid"),
			("building.2.fill", "company office corporate"),
			("building.columns.fill", "bank institution government"),
			("creditcard.fill", "credit card finance pay"),
			("banknote.fill", "cash money budget"),
			("dollarsign.circle.fill", "dollar finance money"),
			("graduationcap.fill", "school university study"),
			("books.vertical.fill", "library books reading"),
			("book.closed.fill", "book notebook"),
			("newspaper.fill", "news press media"),
			("magazine.fill", "magazine reading"),
			("eyeglasses", "reading research review"),
			("magnifyingglass", "search find lookup"),
			("slider.horizontal.3", "settings controls preferences"),
			("gearshape.fill", "settings gear config"),
			("gearshape.2.fill", "system settings gears"),
			("lock.fill", "lock private secure"),
			("key.fill", "key password secret"),
			("shield.fill", "shield security protect"),
			("checkmark.shield.fill", "verified security safe"),
			("bell.badge.fill", "notification unread"),
			("megaphone.fill", "announce marketing"),
			("target", "goal target focus"),
			("scope", "focus precision target"),
			("rosette", "award badge quality"),
			("trophy.fill", "trophy win goal"),
			("medal.fill", "medal achievement")
		]) + make(.tech, [
			("laptopcomputer", "laptop macbook computer"),
			("desktopcomputer", "desktop imac monitor"),
			("display", "monitor screen"),
			("macbook", "macbook laptop"),
			("iphone", "phone mobile ios"),
			("ipad", "tablet ipad"),
			("applewatch", "watch wearable"),
			("keyboard.fill", "keyboard type input"),
			("computermouse.fill", "mouse pointer"),
			("cpu.fill", "cpu processor chip hardware"),
			("memorychip.fill", "ram memory chip"),
			("internaldrive.fill", "disk drive storage"),
			("externaldrive.fill", "external drive backup"),
			("server.rack", "server backend infrastructure"),
			("network", "network internet mesh"),
			("wifi", "wifi wireless internet"),
			("antenna.radiowaves.left.and.right", "signal radio broadcast"),
			("dot.radiowaves.left.and.right", "wireless stream"),
			("icloud.fill", "cloud sync backup"),
			("externaldrive.connected.to.line.below.fill", "nas remote storage"),
			("hammer.fill", "build compile xcode"),
			("wrench.fill", "wrench repair utility"),
			("screwdriver.fill", "screwdriver hardware"),
			("curlybraces", "json code braces"),
			("chevron.left.slash.chevron.right", "code tags"),
			("command", "command shortcut mac"),
			("option", "option key mac"),
			("power", "power switch"),
			("battery.100", "battery charge"),
			("bolt.horizontal.fill", "fast transfer sync"),
			("qrcode", "qr code scan"),
			("barcode", "barcode scan"),
			("ladybug.fill", "bug debug qa"),
			("ant.fill", "bug ant debug"),
			("testtube.2", "experiment lab test"),
			("flask.fill", "science chemistry lab"),
			("atom", "atom react physics science"),
			("function", "math function formula"),
			("sum", "math sum total"),
			("number", "hashtag number channel"),
			("wand.and.stars", "magic ai auto"),
			("brain.head.profile", "ai ml intelligence"),
			("cube.fill", "3d package container"),
			("cube.transparent", "3d wireframe model"),
			("shippingbox.fill", "package release build"),
			("flowchart.fill", "workflow diagram architecture"),
			("point.3.connected.trianglepath.dotted", "graph nodes network"),
			("opticaldisc.fill", "disc media software")
		]) + make(.communication, [
			("bubble.left.fill", "chat comment reply"),
			("bubble.left.and.bubble.right.fill", "conversation forum discuss"),
			("quote.bubble.fill", "quote review testimonial"),
			("ellipsis.bubble.fill", "typing chat message"),
			("phone.fill", "phone call contact"),
			("video.bubble.left.fill", "video chat call"),
			("envelope.open.fill", "mail read inbox"),
			("paperplane.fill", "send telegram share"),
			("at", "mention email handle"),
			("person.fill", "person profile user"),
			("person.crop.circle.fill", "avatar account profile"),
			("person.3.fill", "team community group"),
			("person.badge.key.fill", "admin access"),
			("hand.wave.fill", "hello welcome wave"),
			("hand.raised.fill", "stop attention hand"),
			("hands.sparkles.fill", "celebrate thanks"),
			("heart.text.square.fill", "health feedback note"),
			("star.bubble.fill", "review rating"),
			("exclamationmark.bubble.fill", "alert report"),
			("questionmark.circle.fill", "help faq support"),
			("info.circle.fill", "info about details"),
			("lifepreserver.fill", "support help rescue"),
			("mic.fill", "microphone voice podcast"),
			("waveform", "voice audio sound"),
			("speaker.wave.2.fill", "audio sound volume"),
			("bell.and.waves.left.and.right.fill", "ring alert"),
			("shareplay", "share collaborate together"),
			("rectangle.connected.to.line.below", "broadcast share"),
			("globe.americas.fill", "world americas"),
			("globe.europe.africa.fill", "world europe africa"),
			("globe.asia.australia.fill", "world asia pacific"),
			("translate", "language translate")
		]) + make(.media, [
			("play.fill", "play video start"),
			("play.rectangle.fill", "youtube video stream"),
			("film.fill", "film cinema movie"),
			("tv.fill", "tv television show"),
			("popcorn.fill", "movies cinema watch"),
			("ticket.fill", "ticket show event"),
			("camera.fill", "camera photography"),
			("photo.fill", "photo image gallery"),
			("photo.on.rectangle.angled", "photos album"),
			("sparkles.rectangle.stack.fill", "memories gallery"),
			("paintbrush.fill", "brush design art"),
			("paintbrush.pointed.fill", "fine art draw"),
			("pencil", "pencil write sketch"),
			("pencil.and.outline", "edit draft"),
			("highlighter", "highlight mark"),
			("lasso", "select design"),
			("eyedropper", "color picker"),
			("swatchpalette.fill", "colors swatches theme"),
			("wand.and.rays", "magic retouch"),
			("crop", "crop edit photo"),
			("camera.filters", "filters color"),
			("music.note.list", "playlist music"),
			("music.quarternote.3", "music album"),
			("headphones", "headphones listen podcast"),
			("hifispeaker.fill", "speaker stereo"),
			("guitars.fill", "guitar band music"),
			("pianokeys", "piano music"),
			("theatermasks.fill", "theater drama arts"),
			("gamecontroller.fill", "gaming console play"),
			("dice.fill", "board games luck"),
			("puzzlepiece.fill", "puzzle extension plugin"),
			("puzzlepiece.extension.fill", "extension addon")
		]) + make(.nature, [
			("sun.horizon.fill", "sunrise sunset morning"),
			("sunrise.fill", "sunrise dawn"),
			("sunset.fill", "sunset dusk"),
			("moon.stars.fill", "night stars astronomy"),
			("cloud.sun.fill", "partly cloudy weather"),
			("cloud.rain.fill", "rain weather"),
			("cloud.bolt.fill", "storm thunder lightning"),
			("cloud.snow.fill", "snow winter"),
			("wind", "wind breeze air"),
			("snowflake", "snow ice winter"),
			("rainbow", "rainbow colorful"),
			("drop.fill", "water drop liquid"),
			("humidity.fill", "water humidity"),
			("thermometer.medium", "temperature weather"),
			("tornado", "storm weather"),
			("hurricane", "cyclone weather"),
			("tree.fill", "tree forest park"),
			("carrot.fill", "vegetable food"),
			("camera.macro", "flower macro nature"),
			("allergens", "pollen nature"),
			("hare.fill", "rabbit fast animal"),
			("tortoise.fill", "turtle slow animal"),
			("bird.fill", "bird fly nature"),
			("fish.fill", "fish ocean sea"),
			("lizard.fill", "lizard reptile"),
			("cat.fill", "cat pet"),
			("dog.fill", "dog pet"),
			("mountain.2.fill", "mountains hike outdoor"),
			("water.waves", "ocean sea waves"),
			("fossil.shell.fill", "shell beach")
		]) + make(.travel, [
			("airplane.departure", "flight depart travel"),
			("airplane.arrival", "flight arrive travel"),
			("car.2.fill", "traffic cars drive"),
			("bus.fill", "bus transit"),
			("bicycle", "bike cycle ride"),
			("scooter", "scooter commute"),
			("ferry.fill", "ferry boat sea"),
			("sailboat.fill", "sailing yacht ocean"),
			("fuelpump.fill", "gas station fuel"),
			("ev.charger.fill", "electric vehicle charge"),
			("parkingsign.circle.fill", "parking car"),
			("mappin.and.ellipse", "location pin place"),
			("location.fill", "gps navigate arrow"),
			("location.north.line.fill", "compass north"),
			("safari.fill", "compass explore web"),
			("signpost.right.fill", "direction guide"),
			("binoculars.fill", "explore scout watch"),
			("suitcase.fill", "luggage trip vacation"),
			("suitcase.rolling.fill", "travel luggage"),
			("backpack.fill", "backpack hike school"),
			("tent.fill", "camping outdoor"),
			("beach.umbrella.fill", "beach summer vacation"),
			("house.fill", "home house"),
			("house.lodge.fill", "cabin retreat"),
			("building.fill", "building city"),
			("storefront.fill", "shop store local"),
			("cart.fill", "shopping cart ecommerce"),
			("basket.fill", "groceries basket")
		]) + make(.lifestyle, [
			("cup.and.saucer.fill", "coffee cafe tea"),
			("mug.fill", "mug hot drink"),
			("wineglass.fill", "wine bar drink"),
			("birthday.cake.fill", "cake celebrate birthday"),
			("takeoutbag.and.cup.and.straw.fill", "takeout food lunch"),
			("frying.pan.fill", "cooking recipe kitchen"),
			("carrot", "healthy food"),
			("heart.circle.fill", "health wellness"),
			("figure.walk", "walk fitness"),
			("figure.run", "run jog cardio"),
			("figure.mind.and.body", "yoga meditate zen"),
			("figure.hiking", "hike trail"),
			("sportscourt.fill", "sports court"),
			("soccerball", "soccer football"),
			("basketball.fill", "basketball"),
			("tennisball.fill", "tennis"),
			("football.fill", "football"),
			("volleyball.fill", "volleyball"),
			("tshirt.fill", "fashion clothes"),
			("shoeprints.fill", "steps walk"),
			("crown.fill", "king queen vip"),
			("diamond.fill", "diamond gem luxury"),
			("seal.fill", "badge stamp"),
			("hexagon.fill", "hexagon shape"),
			("pentagon.fill", "pentagon shape"),
			("octagon.fill", "octagon shape"),
			("capsule.fill", "capsule pill shape"),
			("rhombus.fill", "rhombus shape"),
			("infinity", "infinity endless"),
			("command.circle.fill", "command shortcuts"),
			("lamp.desk.fill", "desk study workspace"),
			("sofa.fill", "living room relax"),
			("chair.lounge.fill", "relax chair"),
			("washer.fill", "home chores"),
			("umbrella.fill", "umbrella rain")
		])
	}()
}

struct SidebarIconPickerPopover: View {
	@Binding var selectedIcon: String
	var colorTintHex: Binding<String?>?
	var showsReset: Bool = false
	var resetLabel: String = "Reset"
	var theme: SpaceTheme = .default
	var onSelect: (String) -> Void
	var onReset: (() -> Void)?
	var onTintChange: ((String?) -> Void)?

	@Environment(\.colorScheme) private var environmentColorScheme
	@State private var activeTab: SidebarIconPickerTab
	@State private var searchQuery = ""
	@State private var activeEmojiCategory: SidebarEmojiCategory = .smileys
	@State private var activeSymbolCategory: SidebarSymbolCategory = .featured

	init(
		selectedIcon: Binding<String>,
		colorTintHex: Binding<String?>? = nil,
		showsReset: Bool = false,
		resetLabel: String = "Reset",
		theme: SpaceTheme = .default,
		initialTab: SidebarIconPickerTab? = nil,
		onSelect: @escaping (String) -> Void,
		onReset: (() -> Void)? = nil,
		onTintChange: ((String?) -> Void)? = nil
	) {
		self._selectedIcon = selectedIcon
		self.colorTintHex = colorTintHex
		self.showsReset = showsReset
		self.resetLabel = resetLabel
		self.theme = theme
		self.onSelect = onSelect
		self.onReset = onReset
		self.onTintChange = onTintChange
		let resolvedInitial: SidebarIconPickerTab
		if let initialTab {
			resolvedInitial = initialTab
		} else {
			let current = selectedIcon.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
			if current.isEmpty || SidebarIconPickerCatalog.isValidSystemSymbol(current) {
				resolvedInitial = .icon
			} else {
				resolvedInitial = .emoji
			}
		}
		self._activeTab = State(initialValue: resolvedInitial)
	}

	private var isDarkSurface: Bool {
		let sys = SidebarPopoverAppearance.resolvedSystemColorScheme(fallback: environmentColorScheme)
		return SidebarPopoverAppearance.isDark(for: theme, systemColorScheme: sys)
	}

	private var trimmedQuery: String {
		searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private var filteredEmojis: [SidebarEmojiEntry] {
		SidebarIconPickerCatalog.searchEmojis(query: searchQuery)
	}

	private var filteredSymbols: [SidebarSymbolEntry] {
		SidebarIconPickerCatalog.searchSymbols(query: searchQuery)
	}

	private let emojiColumns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
	private let symbolColumns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 8)

	var body: some View {
		VStack(spacing: 0) {
			headerBar
				.padding(.top, 12)
				.padding(.horizontal, 12)
				.padding(.bottom, 10)

			searchBar
				.padding(.horizontal, 12)
				.padding(.bottom, 8)

			if activeTab == .emoji {
				emojiGridBody
			} else {
				symbolGridBody
			}

			if let colorTintHex {
				Divider()
					.opacity(0.6)
				folderTintBar(selection: colorTintHex)
					.padding(.horizontal, 12)
					.padding(.vertical, 8)
			}
		}
		.frame(width: 294)
	}

	private var headerBar: some View {
		ZStack {
			HStack(spacing: 0) {
				ForEach(SidebarIconPickerTab.allCases, id: \.self) { tab in
					let selected = activeTab == tab
					Button {
						activeTab = tab
					} label: {
						Text(tab.title)
							.font(.system(size: 13, weight: selected ? .semibold : .medium))
							.foregroundColor(
								selected
									? .white
									: Color.primary.opacity(isDarkSurface ? 0.86 : 0.78)
							)
							.frame(width: 68, height: 28)
							.background(
								RoundedRectangle(cornerRadius: 7, style: .continuous)
									.fill(
										selected
											? Color(red: 0.05, green: 0.50, blue: 1.0)
											: Color.clear
									)
							)
							.overlay(
								RoundedRectangle(cornerRadius: 7, style: .continuous)
									.strokeBorder(
										selected
											? Color(red: 0.25, green: 0.65, blue: 1.0).opacity(0.55)
											: Color.clear,
										lineWidth: 1.5
									)
							)
							.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
					}
					.buttonStyle(.plain)
					.focusable(false)
					.accessibilityLabel(Text(tab.title))
				}
			}
			.padding(2)
			.background(
				RoundedRectangle(cornerRadius: 9, style: .continuous)
					.fill(Color.primary.opacity(isDarkSurface ? 0.14 : 0.08))
			)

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
	}

	private var searchBar: some View {
		HStack(spacing: 6) {
			Image(systemName: "magnifyingglass")
				.font(.system(size: 12.5, weight: .medium))
				.foregroundColor(.secondary)

			TextField(
				activeTab == .emoji ? "Search" : "Search icons or SF Symbol...",
				text: $searchQuery
			)
			.textFieldStyle(.plain)
			.font(.system(size: 13))
			.onSubmit {
				commitTopSearchResult()
			}

			if !searchQuery.isEmpty {
				Button {
					searchQuery = ""
				} label: {
					Image(systemName: "xmark.circle.fill")
						.font(.system(size: 12))
						.foregroundColor(.secondary.opacity(0.8))
				}
				.buttonStyle(.plain)
				.focusable(false)
				.accessibilityLabel(Text("Clear Search"))
			}
		}
		.padding(.horizontal, 9)
		.frame(height: 30)
		.background(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.fill(isDarkSurface ? Color.black.opacity(0.32) : Color.black.opacity(0.06))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.strokeBorder(Color.primary.opacity(isDarkSurface ? 0.10 : 0.08), lineWidth: 0.5)
		)
	}

	private var emojiGridBody: some View {
		ScrollViewReader { proxy in
			VStack(spacing: 0) {
				ScrollView(.vertical) {
					if trimmedQuery.isEmpty {
						LazyVStack(alignment: .leading, spacing: 8) {
							ForEach(SidebarEmojiCategory.allCases) { category in
								let entries = SidebarIconPickerCatalog.emojis(in: category)
								VStack(alignment: .leading, spacing: 4) {
									if category != .smileys {
										Text(category.title)
											.font(.system(size: 11, weight: .semibold))
											.foregroundColor(.secondary)
											.padding(.horizontal, 4)
											.padding(.top, 4)
									}
									LazyVGrid(columns: emojiColumns, spacing: 3) {
										ForEach(entries) { entry in
											EmojiGridCell(
												emoji: entry.emoji,
												isSelected: selectedIcon == entry.emoji,
												isDarkSurface: isDarkSurface
											) {
												selectedIcon = entry.emoji
												onSelect(entry.emoji)
											}
										}
									}
								}
								.id(category.id)
							}
						}
						.padding(.horizontal, 10)
						.padding(.vertical, 4)
					} else if filteredEmojis.isEmpty {
						emptySearchState(message: "No matching emojis")
					} else {
						LazyVGrid(columns: emojiColumns, spacing: 3) {
							ForEach(filteredEmojis) { entry in
								EmojiGridCell(
									emoji: entry.emoji,
									isSelected: selectedIcon == entry.emoji,
									isDarkSurface: isDarkSurface
								) {
									selectedIcon = entry.emoji
									onSelect(entry.emoji)
								}
							}
						}
						.padding(.horizontal, 10)
						.padding(.vertical, 4)
					}
				}
				.frame(height: 220)

				if trimmedQuery.isEmpty {
					Divider()
						.opacity(0.6)
					HStack(spacing: 2) {
						ForEach(SidebarEmojiCategory.allCases) { category in
							let isActive = activeEmojiCategory == category
							Button {
								activeEmojiCategory = category
								withAnimation(.easeInOut(duration: 0.16)) {
									proxy.scrollTo(category.id, anchor: .top)
								}
							} label: {
								Image(systemName: category.barSymbol)
									.font(.system(size: 13.5, weight: isActive ? .semibold : .regular))
									.foregroundColor(
										isActive
											? Color.primary
											: Color.secondary.opacity(0.85)
									)
									.frame(maxWidth: .infinity)
									.frame(height: 28)
									.background(
										RoundedRectangle(cornerRadius: 6, style: .continuous)
											.fill(isActive ? Color.primary.opacity(isDarkSurface ? 0.14 : 0.09) : Color.clear)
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
					.padding(.vertical, 6)
				}
			}
		}
	}

	private var symbolGridBody: some View {
		ScrollViewReader { proxy in
			VStack(spacing: 0) {
				ScrollView(.vertical) {
					if trimmedQuery.isEmpty {
						LazyVStack(alignment: .leading, spacing: 8) {
							ForEach(SidebarSymbolCategory.allCases) { category in
								let entries = SidebarIconPickerCatalog.symbols(in: category)
								if !entries.isEmpty {
									VStack(alignment: .leading, spacing: 4) {
										if category != .featured {
											Text(category.title)
												.font(.system(size: 11, weight: .semibold))
												.foregroundColor(.secondary)
												.padding(.horizontal, 4)
												.padding(.top, 4)
										}
										LazyVGrid(columns: symbolColumns, spacing: 2) {
											ForEach(entries) { entry in
												SymbolGridCell(
													symbolName: entry.name,
													isSelected: selectedIcon == entry.name,
													isDarkSurface: isDarkSurface
												) {
													selectedIcon = entry.name
													onSelect(entry.name)
												}
											}
										}
									}
									.id(category.id)
								}
							}
						}
						.padding(.horizontal, 10)
						.padding(.vertical, 4)
					} else if filteredSymbols.isEmpty {
						emptySearchState(message: "No matching icons")
					} else {
						LazyVGrid(columns: symbolColumns, spacing: 2) {
							ForEach(filteredSymbols) { entry in
								SymbolGridCell(
									symbolName: entry.name,
									isSelected: selectedIcon == entry.name,
									isDarkSurface: isDarkSurface
								) {
									selectedIcon = entry.name
									onSelect(entry.name)
								}
							}
						}
						.padding(.horizontal, 10)
						.padding(.vertical, 4)
					}
				}
				.frame(height: 242)

				if trimmedQuery.isEmpty {
					Divider()
						.opacity(0.6)
					HStack(spacing: 2) {
						ForEach(SidebarSymbolCategory.allCases) { category in
							let isActive = activeSymbolCategory == category
							Button {
								activeSymbolCategory = category
								withAnimation(.easeInOut(duration: 0.16)) {
									proxy.scrollTo(category.id, anchor: .top)
								}
							} label: {
								Image(systemName: category.barSymbol)
									.font(.system(size: 13, weight: isActive ? .semibold : .regular))
									.foregroundColor(
										isActive
											? Color.primary
											: Color.secondary.opacity(0.85)
									)
									.frame(maxWidth: .infinity)
									.frame(height: 28)
									.background(
										RoundedRectangle(cornerRadius: 6, style: .continuous)
											.fill(isActive ? Color.primary.opacity(isDarkSurface ? 0.14 : 0.09) : Color.clear)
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
					.padding(.vertical, 6)
				}
			}
		}
	}

	private func folderTintBar(selection: Binding<String?>) -> some View {
		HStack(spacing: 8) {
			Text("Color")
				.font(.system(size: 11.5, weight: .medium))
				.foregroundColor(.secondary)

			Spacer(minLength: 4)

			HStack(spacing: 7) {
				ForEach(Array(SidebarAppearance.folderColorHexPresets.enumerated()), id: \.offset) { _, hex in
					let isSelected = selection.wrappedValue == hex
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

	private func emptySearchState(message: String) -> some View {
		VStack(spacing: 6) {
			Image(systemName: "magnifyingglass")
				.font(.system(size: 18, weight: .regular))
				.foregroundColor(.secondary.opacity(0.6))
			Text(message)
				.font(.system(size: 12))
				.foregroundColor(.secondary)
		}
		.frame(maxWidth: .infinity)
		.frame(height: 180)
	}

	private func commitTopSearchResult() {
		guard !trimmedQuery.isEmpty else { return }
		if activeTab == .emoji, let first = filteredEmojis.first {
			selectedIcon = first.emoji
			onSelect(first.emoji)
		} else if activeTab == .icon, let first = filteredSymbols.first {
			selectedIcon = first.name
			onSelect(first.name)
		}
	}
}

private struct EmojiGridCell: View {
	let emoji: String
	let isSelected: Bool
	let isDarkSurface: Bool
	let action: () -> Void
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			Text(emoji)
				.font(.system(size: 22))
				.frame(width: 34, height: 34)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(cellFill)
				)
				.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
	}

	private var cellFill: Color {
		if isSelected {
			return Color.accentColor.opacity(0.24)
		}
		if hovered {
			return Color.primary.opacity(isDarkSurface ? 0.14 : 0.08)
		}
		return .clear
	}
}

private struct SymbolGridCell: View {
	let symbolName: String
	let isSelected: Bool
	let isDarkSurface: Bool
	let action: () -> Void
	@State private var hovered = false

	private var accessibilityTitle: String {
		if let custom = ArcCustomSpaceIcon(rawValue: symbolName) {
			return custom.accessibilityTitle
		}
		return symbolName.replacingOccurrences(of: ".", with: " ")
	}

	var body: some View {
		Button(action: action) {
			SidebarSpaceIconView(
				iconName: symbolName,
				size: 16,
				weight: .semibold,
				color: isDarkSurface
					? Color.white.opacity(isSelected || hovered ? 0.98 : 0.92)
					: Color.black.opacity(isSelected || hovered ? 0.90 : 0.78)
			)
			.frame(width: 32, height: 32)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(cellFill)
			)
			.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
		}
		.buttonStyle(.plain)
		.focusable(false)
		.onHover { hovered = $0 }
		.arcHoverTransition(value: hovered)
		.help(accessibilityTitle)
		.accessibilityLabel(Text(accessibilityTitle))
	}

	private var cellFill: Color {
		if isSelected {
			return isDarkSurface ? Color.white.opacity(0.24) : Color.black.opacity(0.14)
		}
		if hovered {
			return isDarkSurface ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
		}
		return .clear
	}
}
