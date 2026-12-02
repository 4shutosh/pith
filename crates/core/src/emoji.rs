#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Emoji {
    pub shortcode: &'static str,
    pub glyph: &'static str,
    pub aliases: &'static [&'static str],
}

pub const CATALOG: &[Emoji] = &[
    Emoji {
        shortcode: "thumbsup",
        glyph: "👍",
        aliases: &["+1", "yes", "approve"],
    },
    Emoji {
        shortcode: "thumbsdown",
        glyph: "👎",
        aliases: &["-1", "no"],
    },
    Emoji {
        shortcode: "fire",
        glyph: "🔥",
        aliases: &["lit", "hot"],
    },
    Emoji {
        shortcode: "rocket",
        glyph: "🚀",
        aliases: &["launch"],
    },
    Emoji {
        shortcode: "tada",
        glyph: "🎉",
        aliases: &["party", "hooray", "celebrate"],
    },
    Emoji {
        shortcode: "sparkles",
        glyph: "✨",
        aliases: &["magic", "shine"],
    },
    Emoji {
        shortcode: "heart",
        glyph: "❤️",
        aliases: &["love"],
    },
    Emoji {
        shortcode: "eyes",
        glyph: "👀",
        aliases: &["look", "watching"],
    },
    Emoji {
        shortcode: "clap",
        glyph: "👏",
        aliases: &["applause"],
    },
    Emoji {
        shortcode: "raised_hands",
        glyph: "🙌",
        aliases: &["yay"],
    },
    Emoji {
        shortcode: "pray",
        glyph: "🙏",
        aliases: &["thanks", "please", "namaste"],
    },
    Emoji {
        shortcode: "100",
        glyph: "💯",
        aliases: &["perfect"],
    },
    Emoji {
        shortcode: "white_check_mark",
        glyph: "✅",
        aliases: &["check", "done"],
    },
    Emoji {
        shortcode: "x",
        glyph: "❌",
        aliases: &["cross", "wrong"],
    },
    Emoji {
        shortcode: "wave",
        glyph: "👋",
        aliases: &["hello", "hi", "bye"],
    },
    Emoji {
        shortcode: "ok_hand",
        glyph: "👌",
        aliases: &["okay"],
    },
    Emoji {
        shortcode: "muscle",
        glyph: "💪",
        aliases: &["strong", "flex"],
    },
    Emoji {
        shortcode: "handshake",
        glyph: "🤝",
        aliases: &["deal", "agree"],
    },
    Emoji {
        shortcode: "crossed_fingers",
        glyph: "🤞",
        aliases: &["luck"],
    },
    Emoji {
        shortcode: "v",
        glyph: "✌️",
        aliases: &["peace"],
    },
    Emoji {
        shortcode: "point_right",
        glyph: "👉",
        aliases: &[],
    },
    Emoji {
        shortcode: "point_left",
        glyph: "👈",
        aliases: &[],
    },
    Emoji {
        shortcode: "point_up",
        glyph: "☝️",
        aliases: &[],
    },
    Emoji {
        shortcode: "point_down",
        glyph: "👇",
        aliases: &[],
    },
    Emoji {
        shortcode: "raised_hand",
        glyph: "✋",
        aliases: &["stop_hand"],
    },
    Emoji {
        shortcode: "fist",
        glyph: "✊",
        aliases: &[],
    },
    Emoji {
        shortcode: "punch",
        glyph: "👊",
        aliases: &["fist_bump"],
    },
    Emoji {
        shortcode: "pinched_fingers",
        glyph: "🤌",
        aliases: &["chefs_kiss"],
    },
    Emoji {
        shortcode: "heart_hands",
        glyph: "🫶",
        aliases: &[],
    },
    Emoji {
        shortcode: "writing_hand",
        glyph: "✍️",
        aliases: &["write"],
    },
    Emoji {
        shortcode: "shrug",
        glyph: "🤷",
        aliases: &["idk"],
    },
    Emoji {
        shortcode: "facepalm",
        glyph: "🤦",
        aliases: &["doh"],
    },
    Emoji {
        shortcode: "smile",
        glyph: "😄",
        aliases: &["happy"],
    },
    Emoji {
        shortcode: "grinning",
        glyph: "😀",
        aliases: &[],
    },
    Emoji {
        shortcode: "smiley",
        glyph: "😃",
        aliases: &[],
    },
    Emoji {
        shortcode: "grin",
        glyph: "😁",
        aliases: &[],
    },
    Emoji {
        shortcode: "laughing",
        glyph: "😆",
        aliases: &["satisfied"],
    },
    Emoji {
        shortcode: "sweat_smile",
        glyph: "😅",
        aliases: &["phew"],
    },
    Emoji {
        shortcode: "joy",
        glyph: "😂",
        aliases: &["lol", "tears_of_joy"],
    },
    Emoji {
        shortcode: "rofl",
        glyph: "🤣",
        aliases: &["lmao"],
    },
    Emoji {
        shortcode: "slightly_smiling_face",
        glyph: "🙂",
        aliases: &[],
    },
    Emoji {
        shortcode: "upside_down_face",
        glyph: "🙃",
        aliases: &[],
    },
    Emoji {
        shortcode: "wink",
        glyph: "😉",
        aliases: &[],
    },
    Emoji {
        shortcode: "blush",
        glyph: "😊",
        aliases: &[],
    },
    Emoji {
        shortcode: "innocent",
        glyph: "😇",
        aliases: &["angel"],
    },
    Emoji {
        shortcode: "heart_eyes",
        glyph: "😍",
        aliases: &[],
    },
    Emoji {
        shortcode: "star_struck",
        glyph: "🤩",
        aliases: &["wow"],
    },
    Emoji {
        shortcode: "kissing_heart",
        glyph: "😘",
        aliases: &[],
    },
    Emoji {
        shortcode: "yum",
        glyph: "😋",
        aliases: &["delicious"],
    },
    Emoji {
        shortcode: "stuck_out_tongue",
        glyph: "😛",
        aliases: &[],
    },
    Emoji {
        shortcode: "stuck_out_tongue_winking_eye",
        glyph: "😜",
        aliases: &[],
    },
    Emoji {
        shortcode: "zany_face",
        glyph: "🤪",
        aliases: &["crazy"],
    },
    Emoji {
        shortcode: "thinking",
        glyph: "🤔",
        aliases: &["thinking_face", "hmm"],
    },
    Emoji {
        shortcode: "saluting_face",
        glyph: "🫡",
        aliases: &["salute"],
    },
    Emoji {
        shortcode: "shushing_face",
        glyph: "🤫",
        aliases: &["shh", "quiet"],
    },
    Emoji {
        shortcode: "zipper_mouth_face",
        glyph: "🤐",
        aliases: &["secret"],
    },
    Emoji {
        shortcode: "raised_eyebrow",
        glyph: "🤨",
        aliases: &["skeptical"],
    },
    Emoji {
        shortcode: "neutral_face",
        glyph: "😐",
        aliases: &["meh"],
    },
    Emoji {
        shortcode: "expressionless",
        glyph: "😑",
        aliases: &[],
    },
    Emoji {
        shortcode: "no_mouth",
        glyph: "😶",
        aliases: &[],
    },
    Emoji {
        shortcode: "smirk",
        glyph: "😏",
        aliases: &[],
    },
    Emoji {
        shortcode: "unamused",
        glyph: "😒",
        aliases: &[],
    },
    Emoji {
        shortcode: "roll_eyes",
        glyph: "🙄",
        aliases: &[],
    },
    Emoji {
        shortcode: "grimacing",
        glyph: "😬",
        aliases: &["awkward"],
    },
    Emoji {
        shortcode: "relieved",
        glyph: "😌",
        aliases: &[],
    },
    Emoji {
        shortcode: "pensive",
        glyph: "😔",
        aliases: &[],
    },
    Emoji {
        shortcode: "sleepy",
        glyph: "😪",
        aliases: &[],
    },
    Emoji {
        shortcode: "sleeping",
        glyph: "😴",
        aliases: &["tired"],
    },
    Emoji {
        shortcode: "drooling_face",
        glyph: "🤤",
        aliases: &[],
    },
    Emoji {
        shortcode: "melting_face",
        glyph: "🫠",
        aliases: &["melt"],
    },
    Emoji {
        shortcode: "peeking_eye",
        glyph: "🫣",
        aliases: &["peek"],
    },
    Emoji {
        shortcode: "smiling_face_with_tear",
        glyph: "🥲",
        aliases: &[],
    },
    Emoji {
        shortcode: "holding_back_tears",
        glyph: "🥹",
        aliases: &[],
    },
    Emoji {
        shortcode: "mask",
        glyph: "😷",
        aliases: &["sick"],
    },
    Emoji {
        shortcode: "thermometer_face",
        glyph: "🤒",
        aliases: &["fever"],
    },
    Emoji {
        shortcode: "nauseated_face",
        glyph: "🤢",
        aliases: &[],
    },
    Emoji {
        shortcode: "sneezing_face",
        glyph: "🤧",
        aliases: &[],
    },
    Emoji {
        shortcode: "hot_face",
        glyph: "🥵",
        aliases: &[],
    },
    Emoji {
        shortcode: "cold_face",
        glyph: "🥶",
        aliases: &["freezing"],
    },
    Emoji {
        shortcode: "woozy_face",
        glyph: "🥴",
        aliases: &[],
    },
    Emoji {
        shortcode: "dizzy_face",
        glyph: "😵",
        aliases: &[],
    },
    Emoji {
        shortcode: "exploding_head",
        glyph: "🤯",
        aliases: &["mind_blown"],
    },
    Emoji {
        shortcode: "cowboy",
        glyph: "🤠",
        aliases: &["yeehaw"],
    },
    Emoji {
        shortcode: "partying_face",
        glyph: "🥳",
        aliases: &[],
    },
    Emoji {
        shortcode: "sunglasses",
        glyph: "😎",
        aliases: &["cool_face"],
    },
    Emoji {
        shortcode: "nerd_face",
        glyph: "🤓",
        aliases: &["nerd"],
    },
    Emoji {
        shortcode: "monocle_face",
        glyph: "🧐",
        aliases: &["inspect"],
    },
    Emoji {
        shortcode: "confused",
        glyph: "😕",
        aliases: &[],
    },
    Emoji {
        shortcode: "worried",
        glyph: "😟",
        aliases: &[],
    },
    Emoji {
        shortcode: "slightly_frowning_face",
        glyph: "🙁",
        aliases: &[],
    },
    Emoji {
        shortcode: "open_mouth",
        glyph: "😮",
        aliases: &[],
    },
    Emoji {
        shortcode: "hushed",
        glyph: "😯",
        aliases: &[],
    },
    Emoji {
        shortcode: "astonished",
        glyph: "😲",
        aliases: &[],
    },
    Emoji {
        shortcode: "flushed",
        glyph: "😳",
        aliases: &[],
    },
    Emoji {
        shortcode: "pleading_face",
        glyph: "🥺",
        aliases: &[],
    },
    Emoji {
        shortcode: "cry",
        glyph: "😢",
        aliases: &["sad"],
    },
    Emoji {
        shortcode: "sob",
        glyph: "😭",
        aliases: &["crying"],
    },
    Emoji {
        shortcode: "scream",
        glyph: "😱",
        aliases: &["omg"],
    },
    Emoji {
        shortcode: "sweat",
        glyph: "😓",
        aliases: &[],
    },
    Emoji {
        shortcode: "disappointed",
        glyph: "😞",
        aliases: &[],
    },
    Emoji {
        shortcode: "weary",
        glyph: "😩",
        aliases: &[],
    },
    Emoji {
        shortcode: "tired_face",
        glyph: "😫",
        aliases: &[],
    },
    Emoji {
        shortcode: "yawning_face",
        glyph: "🥱",
        aliases: &["yawn"],
    },
    Emoji {
        shortcode: "triumph",
        glyph: "😤",
        aliases: &[],
    },
    Emoji {
        shortcode: "rage",
        glyph: "😡",
        aliases: &["angry", "mad"],
    },
    Emoji {
        shortcode: "cursing_face",
        glyph: "🤬",
        aliases: &["swear"],
    },
    Emoji {
        shortcode: "smiling_imp",
        glyph: "😈",
        aliases: &["devil"],
    },
    Emoji {
        shortcode: "skull",
        glyph: "💀",
        aliases: &["dead"],
    },
    Emoji {
        shortcode: "poop",
        glyph: "💩",
        aliases: &["hankey"],
    },
    Emoji {
        shortcode: "clown_face",
        glyph: "🤡",
        aliases: &["clown"],
    },
    Emoji {
        shortcode: "ghost",
        glyph: "👻",
        aliases: &[],
    },
    Emoji {
        shortcode: "alien",
        glyph: "👽",
        aliases: &[],
    },
    Emoji {
        shortcode: "robot",
        glyph: "🤖",
        aliases: &["bot"],
    },
    Emoji {
        shortcode: "orange_heart",
        glyph: "🧡",
        aliases: &[],
    },
    Emoji {
        shortcode: "yellow_heart",
        glyph: "💛",
        aliases: &[],
    },
    Emoji {
        shortcode: "green_heart",
        glyph: "💚",
        aliases: &[],
    },
    Emoji {
        shortcode: "blue_heart",
        glyph: "💙",
        aliases: &[],
    },
    Emoji {
        shortcode: "purple_heart",
        glyph: "💜",
        aliases: &[],
    },
    Emoji {
        shortcode: "black_heart",
        glyph: "🖤",
        aliases: &[],
    },
    Emoji {
        shortcode: "white_heart",
        glyph: "🤍",
        aliases: &[],
    },
    Emoji {
        shortcode: "brown_heart",
        glyph: "🤎",
        aliases: &[],
    },
    Emoji {
        shortcode: "pink_heart",
        glyph: "🩷",
        aliases: &[],
    },
    Emoji {
        shortcode: "broken_heart",
        glyph: "💔",
        aliases: &[],
    },
    Emoji {
        shortcode: "sparkling_heart",
        glyph: "💖",
        aliases: &[],
    },
    Emoji {
        shortcode: "heartbeat",
        glyph: "💓",
        aliases: &[],
    },
    Emoji {
        shortcode: "two_hearts",
        glyph: "💕",
        aliases: &[],
    },
    Emoji {
        shortcode: "revolving_hearts",
        glyph: "💞",
        aliases: &[],
    },
    Emoji {
        shortcode: "anger",
        glyph: "💢",
        aliases: &[],
    },
    Emoji {
        shortcode: "boom",
        glyph: "💥",
        aliases: &["collision", "explode"],
    },
    Emoji {
        shortcode: "dizzy",
        glyph: "💫",
        aliases: &[],
    },
    Emoji {
        shortcode: "sweat_drops",
        glyph: "💦",
        aliases: &[],
    },
    Emoji {
        shortcode: "dash",
        glyph: "💨",
        aliases: &["fast"],
    },
    Emoji {
        shortcode: "zzz",
        glyph: "💤",
        aliases: &["sleep"],
    },
    Emoji {
        shortcode: "speech_balloon",
        glyph: "💬",
        aliases: &["comment", "chat"],
    },
    Emoji {
        shortcode: "thought_balloon",
        glyph: "💭",
        aliases: &["thought"],
    },
    Emoji {
        shortcode: "confetti_ball",
        glyph: "🎊",
        aliases: &["confetti"],
    },
    Emoji {
        shortcode: "star",
        glyph: "⭐",
        aliases: &[],
    },
    Emoji {
        shortcode: "star2",
        glyph: "🌟",
        aliases: &["glowing_star"],
    },
    Emoji {
        shortcode: "zap",
        glyph: "⚡",
        aliases: &["lightning", "bolt"],
    },
    Emoji {
        shortcode: "bulb",
        glyph: "💡",
        aliases: &["idea", "tip"],
    },
    Emoji {
        shortcode: "trophy",
        glyph: "🏆",
        aliases: &["win", "winner"],
    },
    Emoji {
        shortcode: "medal",
        glyph: "🏅",
        aliases: &["award"],
    },
    Emoji {
        shortcode: "crown",
        glyph: "👑",
        aliases: &["king", "queen"],
    },
    Emoji {
        shortcode: "gem",
        glyph: "💎",
        aliases: &["diamond"],
    },
    Emoji {
        shortcode: "moneybag",
        glyph: "💰",
        aliases: &["money"],
    },
    Emoji {
        shortcode: "dollar",
        glyph: "💵",
        aliases: &["cash"],
    },
    Emoji {
        shortcode: "money_with_wings",
        glyph: "💸",
        aliases: &["spend"],
    },
    Emoji {
        shortcode: "chart_with_upwards_trend",
        glyph: "📈",
        aliases: &["stonks", "growth"],
    },
    Emoji {
        shortcode: "chart_with_downwards_trend",
        glyph: "📉",
        aliases: &["decline"],
    },
    Emoji {
        shortcode: "bar_chart",
        glyph: "📊",
        aliases: &["metrics", "stats"],
    },
    Emoji {
        shortcode: "heavy_check_mark",
        glyph: "✔️",
        aliases: &["checkmark"],
    },
    Emoji {
        shortcode: "negative_squared_cross_mark",
        glyph: "❎",
        aliases: &[],
    },
    Emoji {
        shortcode: "warning",
        glyph: "⚠️",
        aliases: &["warn", "caution"],
    },
    Emoji {
        shortcode: "no_entry",
        glyph: "⛔",
        aliases: &["blocked"],
    },
    Emoji {
        shortcode: "no_entry_sign",
        glyph: "🚫",
        aliases: &["prohibited", "ban"],
    },
    Emoji {
        shortcode: "stop_sign",
        glyph: "🛑",
        aliases: &["stop"],
    },
    Emoji {
        shortcode: "question",
        glyph: "❓",
        aliases: &[],
    },
    Emoji {
        shortcode: "exclamation",
        glyph: "❗",
        aliases: &["important"],
    },
    Emoji {
        shortcode: "bangbang",
        glyph: "‼️",
        aliases: &[],
    },
    Emoji {
        shortcode: "interrobang",
        glyph: "⁉️",
        aliases: &[],
    },
    Emoji {
        shortcode: "sos",
        glyph: "🆘",
        aliases: &["help"],
    },
    Emoji {
        shortcode: "information_source",
        glyph: "ℹ️",
        aliases: &["info"],
    },
    Emoji {
        shortcode: "new",
        glyph: "🆕",
        aliases: &[],
    },
    Emoji {
        shortcode: "ok",
        glyph: "🆗",
        aliases: &[],
    },
    Emoji {
        shortcode: "up",
        glyph: "🆙",
        aliases: &[],
    },
    Emoji {
        shortcode: "cool",
        glyph: "🆒",
        aliases: &[],
    },
    Emoji {
        shortcode: "free",
        glyph: "🆓",
        aliases: &[],
    },
    Emoji {
        shortcode: "soon",
        glyph: "🔜",
        aliases: &[],
    },
    Emoji {
        shortcode: "top",
        glyph: "🔝",
        aliases: &[],
    },
    Emoji {
        shortcode: "construction",
        glyph: "🚧",
        aliases: &["wip"],
    },
    Emoji {
        shortcode: "rotating_light",
        glyph: "🚨",
        aliases: &["siren", "alert", "incident"],
    },
    Emoji {
        shortcode: "bell",
        glyph: "🔔",
        aliases: &["notify"],
    },
    Emoji {
        shortcode: "no_bell",
        glyph: "🔕",
        aliases: &["mute"],
    },
    Emoji {
        shortcode: "mega",
        glyph: "📣",
        aliases: &["megaphone", "announce"],
    },
    Emoji {
        shortcode: "loudspeaker",
        glyph: "📢",
        aliases: &[],
    },
    Emoji {
        shortcode: "pushpin",
        glyph: "📌",
        aliases: &["pin"],
    },
    Emoji {
        shortcode: "round_pushpin",
        glyph: "📍",
        aliases: &["location"],
    },
    Emoji {
        shortcode: "bookmark",
        glyph: "🔖",
        aliases: &[],
    },
    Emoji {
        shortcode: "label",
        glyph: "🏷️",
        aliases: &["tag"],
    },
    Emoji {
        shortcode: "link",
        glyph: "🔗",
        aliases: &["url"],
    },
    Emoji {
        shortcode: "paperclip",
        glyph: "📎",
        aliases: &["attach"],
    },
    Emoji {
        shortcode: "lock",
        glyph: "🔒",
        aliases: &["secure", "private"],
    },
    Emoji {
        shortcode: "unlock",
        glyph: "🔓",
        aliases: &[],
    },
    Emoji {
        shortcode: "key",
        glyph: "🔑",
        aliases: &["password"],
    },
    Emoji {
        shortcode: "shield",
        glyph: "🛡️",
        aliases: &["security"],
    },
    Emoji {
        shortcode: "bug",
        glyph: "🐛",
        aliases: &[],
    },
    Emoji {
        shortcode: "beetle",
        glyph: "🪲",
        aliases: &[],
    },
    Emoji {
        shortcode: "wrench",
        glyph: "🔧",
        aliases: &["fix", "tool"],
    },
    Emoji {
        shortcode: "hammer",
        glyph: "🔨",
        aliases: &["build"],
    },
    Emoji {
        shortcode: "hammer_and_wrench",
        glyph: "🛠️",
        aliases: &["tools"],
    },
    Emoji {
        shortcode: "gear",
        glyph: "⚙️",
        aliases: &["settings", "config"],
    },
    Emoji {
        shortcode: "nut_and_bolt",
        glyph: "🔩",
        aliases: &[],
    },
    Emoji {
        shortcode: "toolbox",
        glyph: "🧰",
        aliases: &[],
    },
    Emoji {
        shortcode: "magnet",
        glyph: "🧲",
        aliases: &[],
    },
    Emoji {
        shortcode: "test_tube",
        glyph: "🧪",
        aliases: &["test", "experiment"],
    },
    Emoji {
        shortcode: "microscope",
        glyph: "🔬",
        aliases: &["research"],
    },
    Emoji {
        shortcode: "telescope",
        glyph: "🔭",
        aliases: &["explore"],
    },
    Emoji {
        shortcode: "satellite",
        glyph: "📡",
        aliases: &["signal"],
    },
    Emoji {
        shortcode: "computer",
        glyph: "💻",
        aliases: &["laptop", "code"],
    },
    Emoji {
        shortcode: "desktop_computer",
        glyph: "🖥️",
        aliases: &["desktop"],
    },
    Emoji {
        shortcode: "keyboard",
        glyph: "⌨️",
        aliases: &[],
    },
    Emoji {
        shortcode: "mouse",
        glyph: "🖱️",
        aliases: &[],
    },
    Emoji {
        shortcode: "iphone",
        glyph: "📱",
        aliases: &["phone", "mobile"],
    },
    Emoji {
        shortcode: "battery",
        glyph: "🔋",
        aliases: &[],
    },
    Emoji {
        shortcode: "electric_plug",
        glyph: "🔌",
        aliases: &["plugin"],
    },
    Emoji {
        shortcode: "floppy_disk",
        glyph: "💾",
        aliases: &["save"],
    },
    Emoji {
        shortcode: "cd",
        glyph: "💿",
        aliases: &[],
    },
    Emoji {
        shortcode: "mag",
        glyph: "🔍",
        aliases: &["search"],
    },
    Emoji {
        shortcode: "mag_right",
        glyph: "🔎",
        aliases: &[],
    },
    Emoji {
        shortcode: "package",
        glyph: "📦",
        aliases: &["box", "release"],
    },
    Emoji {
        shortcode: "inbox_tray",
        glyph: "📥",
        aliases: &["inbox"],
    },
    Emoji {
        shortcode: "outbox_tray",
        glyph: "📤",
        aliases: &["outbox"],
    },
    Emoji {
        shortcode: "email",
        glyph: "✉️",
        aliases: &["envelope", "mail"],
    },
    Emoji {
        shortcode: "mailbox",
        glyph: "📫",
        aliases: &[],
    },
    Emoji {
        shortcode: "memo",
        glyph: "📝",
        aliases: &["note", "pencil"],
    },
    Emoji {
        shortcode: "pencil2",
        glyph: "✏️",
        aliases: &["edit"],
    },
    Emoji {
        shortcode: "pen",
        glyph: "🖊️",
        aliases: &[],
    },
    Emoji {
        shortcode: "book",
        glyph: "📖",
        aliases: &["open_book", "read"],
    },
    Emoji {
        shortcode: "books",
        glyph: "📚",
        aliases: &["docs", "library"],
    },
    Emoji {
        shortcode: "notebook",
        glyph: "📓",
        aliases: &[],
    },
    Emoji {
        shortcode: "ledger",
        glyph: "📒",
        aliases: &[],
    },
    Emoji {
        shortcode: "page_facing_up",
        glyph: "📄",
        aliases: &["doc", "file"],
    },
    Emoji {
        shortcode: "clipboard",
        glyph: "📋",
        aliases: &["paste"],
    },
    Emoji {
        shortcode: "file_folder",
        glyph: "📁",
        aliases: &["folder"],
    },
    Emoji {
        shortcode: "open_file_folder",
        glyph: "📂",
        aliases: &[],
    },
    Emoji {
        shortcode: "card_index_dividers",
        glyph: "🗂️",
        aliases: &["archive"],
    },
    Emoji {
        shortcode: "calendar",
        glyph: "📅",
        aliases: &["date", "schedule"],
    },
    Emoji {
        shortcode: "spiral_calendar",
        glyph: "🗓️",
        aliases: &[],
    },
    Emoji {
        shortcode: "alarm_clock",
        glyph: "⏰",
        aliases: &["clock", "time", "reminder"],
    },
    Emoji {
        shortcode: "stopwatch",
        glyph: "⏱️",
        aliases: &["timer"],
    },
    Emoji {
        shortcode: "hourglass",
        glyph: "⌛",
        aliases: &[],
    },
    Emoji {
        shortcode: "hourglass_flowing_sand",
        glyph: "⏳",
        aliases: &["waiting", "pending"],
    },
    Emoji {
        shortcode: "wastebasket",
        glyph: "🗑️",
        aliases: &["trash", "delete"],
    },
    Emoji {
        shortcode: "broom",
        glyph: "🧹",
        aliases: &["cleanup", "clean"],
    },
    Emoji {
        shortcode: "scissors",
        glyph: "✂️",
        aliases: &["cut"],
    },
    Emoji {
        shortcode: "compass",
        glyph: "🧭",
        aliases: &[],
    },
    Emoji {
        shortcode: "world_map",
        glyph: "🗺️",
        aliases: &["map"],
    },
    Emoji {
        shortcode: "earth_americas",
        glyph: "🌎",
        aliases: &["globe", "world"],
    },
    Emoji {
        shortcode: "brain",
        glyph: "🧠",
        aliases: &["smart"],
    },
    Emoji {
        shortcode: "dart",
        glyph: "🎯",
        aliases: &["bullseye", "target", "goal"],
    },
    Emoji {
        shortcode: "jigsaw",
        glyph: "🧩",
        aliases: &["puzzle"],
    },
    Emoji {
        shortcode: "magic_wand",
        glyph: "🪄",
        aliases: &[],
    },
    Emoji {
        shortcode: "crystal_ball",
        glyph: "🔮",
        aliases: &["predict"],
    },
    Emoji {
        shortcode: "red_circle",
        glyph: "🔴",
        aliases: &[],
    },
    Emoji {
        shortcode: "orange_circle",
        glyph: "🟠",
        aliases: &[],
    },
    Emoji {
        shortcode: "yellow_circle",
        glyph: "🟡",
        aliases: &[],
    },
    Emoji {
        shortcode: "green_circle",
        glyph: "🟢",
        aliases: &[],
    },
    Emoji {
        shortcode: "blue_circle",
        glyph: "🔵",
        aliases: &[],
    },
    Emoji {
        shortcode: "purple_circle",
        glyph: "🟣",
        aliases: &[],
    },
    Emoji {
        shortcode: "brown_circle",
        glyph: "🟤",
        aliases: &[],
    },
    Emoji {
        shortcode: "black_circle",
        glyph: "⚫",
        aliases: &[],
    },
    Emoji {
        shortcode: "white_circle",
        glyph: "⚪",
        aliases: &[],
    },
    Emoji {
        shortcode: "red_square",
        glyph: "🟥",
        aliases: &[],
    },
    Emoji {
        shortcode: "orange_square",
        glyph: "🟧",
        aliases: &[],
    },
    Emoji {
        shortcode: "yellow_square",
        glyph: "🟨",
        aliases: &[],
    },
    Emoji {
        shortcode: "green_square",
        glyph: "🟩",
        aliases: &[],
    },
    Emoji {
        shortcode: "blue_square",
        glyph: "🟦",
        aliases: &[],
    },
    Emoji {
        shortcode: "purple_square",
        glyph: "🟪",
        aliases: &[],
    },
    Emoji {
        shortcode: "black_large_square",
        glyph: "⬛",
        aliases: &[],
    },
    Emoji {
        shortcode: "white_large_square",
        glyph: "⬜",
        aliases: &[],
    },
    Emoji {
        shortcode: "large_blue_diamond",
        glyph: "🔷",
        aliases: &[],
    },
    Emoji {
        shortcode: "large_orange_diamond",
        glyph: "🔶",
        aliases: &[],
    },
    Emoji {
        shortcode: "small_blue_diamond",
        glyph: "🔹",
        aliases: &[],
    },
    Emoji {
        shortcode: "small_orange_diamond",
        glyph: "🔸",
        aliases: &[],
    },
    Emoji {
        shortcode: "arrow_up",
        glyph: "⬆️",
        aliases: &[],
    },
    Emoji {
        shortcode: "arrow_down",
        glyph: "⬇️",
        aliases: &[],
    },
    Emoji {
        shortcode: "arrow_left",
        glyph: "⬅️",
        aliases: &[],
    },
    Emoji {
        shortcode: "arrow_right",
        glyph: "➡️",
        aliases: &[],
    },
    Emoji {
        shortcode: "arrow_upper_right",
        glyph: "↗️",
        aliases: &[],
    },
    Emoji {
        shortcode: "arrow_lower_right",
        glyph: "↘️",
        aliases: &[],
    },
    Emoji {
        shortcode: "left_right_arrow",
        glyph: "↔️",
        aliases: &[],
    },
    Emoji {
        shortcode: "arrows_counterclockwise",
        glyph: "🔄",
        aliases: &["sync", "refresh"],
    },
    Emoji {
        shortcode: "repeat",
        glyph: "🔁",
        aliases: &["loop"],
    },
    Emoji {
        shortcode: "fast_forward",
        glyph: "⏩",
        aliases: &[],
    },
    Emoji {
        shortcode: "rewind",
        glyph: "⏪",
        aliases: &[],
    },
    Emoji {
        shortcode: "arrow_forward",
        glyph: "▶️",
        aliases: &["play"],
    },
    Emoji {
        shortcode: "pause_button",
        glyph: "⏸️",
        aliases: &["pause"],
    },
    Emoji {
        shortcode: "stop_button",
        glyph: "⏹️",
        aliases: &[],
    },
    Emoji {
        shortcode: "heavy_plus_sign",
        glyph: "➕",
        aliases: &["plus"],
    },
    Emoji {
        shortcode: "heavy_minus_sign",
        glyph: "➖",
        aliases: &["minus"],
    },
    Emoji {
        shortcode: "infinity",
        glyph: "♾️",
        aliases: &[],
    },
    Emoji {
        shortcode: "sunny",
        glyph: "☀️",
        aliases: &["sun"],
    },
    Emoji {
        shortcode: "partly_sunny",
        glyph: "⛅",
        aliases: &[],
    },
    Emoji {
        shortcode: "cloud",
        glyph: "☁️",
        aliases: &[],
    },
    Emoji {
        shortcode: "rain_cloud",
        glyph: "🌧️",
        aliases: &["rain"],
    },
    Emoji {
        shortcode: "thunder_cloud_and_rain",
        glyph: "⛈️",
        aliases: &["storm"],
    },
    Emoji {
        shortcode: "snowflake",
        glyph: "❄️",
        aliases: &["snow"],
    },
    Emoji {
        shortcode: "rainbow",
        glyph: "🌈",
        aliases: &[],
    },
    Emoji {
        shortcode: "ocean",
        glyph: "🌊",
        aliases: &["water_wave"],
    },
    Emoji {
        shortcode: "droplet",
        glyph: "💧",
        aliases: &["water"],
    },
    Emoji {
        shortcode: "wind_face",
        glyph: "🌬️",
        aliases: &["wind"],
    },
    Emoji {
        shortcode: "crescent_moon",
        glyph: "🌙",
        aliases: &["moon"],
    },
    Emoji {
        shortcode: "full_moon",
        glyph: "🌕",
        aliases: &[],
    },
    Emoji {
        shortcode: "earth_africa",
        glyph: "🌍",
        aliases: &[],
    },
    Emoji {
        shortcode: "earth_asia",
        glyph: "🌏",
        aliases: &[],
    },
    Emoji {
        shortcode: "milky_way",
        glyph: "🌌",
        aliases: &["galaxy", "space"],
    },
    Emoji {
        shortcode: "comet",
        glyph: "☄️",
        aliases: &[],
    },
    Emoji {
        shortcode: "seedling",
        glyph: "🌱",
        aliases: &["sprout", "plant"],
    },
    Emoji {
        shortcode: "herb",
        glyph: "🌿",
        aliases: &[],
    },
    Emoji {
        shortcode: "shamrock",
        glyph: "☘️",
        aliases: &[],
    },
    Emoji {
        shortcode: "four_leaf_clover",
        glyph: "🍀",
        aliases: &["clover"],
    },
    Emoji {
        shortcode: "leaves",
        glyph: "🍃",
        aliases: &[],
    },
    Emoji {
        shortcode: "fallen_leaf",
        glyph: "🍂",
        aliases: &["autumn"],
    },
    Emoji {
        shortcode: "maple_leaf",
        glyph: "🍁",
        aliases: &[],
    },
    Emoji {
        shortcode: "evergreen_tree",
        glyph: "🌲",
        aliases: &["tree"],
    },
    Emoji {
        shortcode: "deciduous_tree",
        glyph: "🌳",
        aliases: &[],
    },
    Emoji {
        shortcode: "palm_tree",
        glyph: "🌴",
        aliases: &[],
    },
    Emoji {
        shortcode: "cactus",
        glyph: "🌵",
        aliases: &[],
    },
    Emoji {
        shortcode: "tulip",
        glyph: "🌷",
        aliases: &[],
    },
    Emoji {
        shortcode: "rose",
        glyph: "🌹",
        aliases: &[],
    },
    Emoji {
        shortcode: "sunflower",
        glyph: "🌻",
        aliases: &[],
    },
    Emoji {
        shortcode: "cherry_blossom",
        glyph: "🌸",
        aliases: &["sakura"],
    },
    Emoji {
        shortcode: "hibiscus",
        glyph: "🌺",
        aliases: &[],
    },
    Emoji {
        shortcode: "bouquet",
        glyph: "💐",
        aliases: &["flowers"],
    },
    Emoji {
        shortcode: "mushroom",
        glyph: "🍄",
        aliases: &[],
    },
    Emoji {
        shortcode: "mountain",
        glyph: "⛰️",
        aliases: &[],
    },
    Emoji {
        shortcode: "volcano",
        glyph: "🌋",
        aliases: &[],
    },
    Emoji {
        shortcode: "desert_island",
        glyph: "🏝️",
        aliases: &["island"],
    },
    Emoji {
        shortcode: "dog",
        glyph: "🐶",
        aliases: &["puppy"],
    },
    Emoji {
        shortcode: "cat",
        glyph: "🐱",
        aliases: &["kitty"],
    },
    Emoji {
        shortcode: "mouse_face",
        glyph: "🐭",
        aliases: &[],
    },
    Emoji {
        shortcode: "hamster",
        glyph: "🐹",
        aliases: &[],
    },
    Emoji {
        shortcode: "rabbit",
        glyph: "🐰",
        aliases: &["bunny"],
    },
    Emoji {
        shortcode: "fox_face",
        glyph: "🦊",
        aliases: &["fox"],
    },
    Emoji {
        shortcode: "bear",
        glyph: "🐻",
        aliases: &[],
    },
    Emoji {
        shortcode: "panda_face",
        glyph: "🐼",
        aliases: &["panda"],
    },
    Emoji {
        shortcode: "koala",
        glyph: "🐨",
        aliases: &[],
    },
    Emoji {
        shortcode: "tiger",
        glyph: "🐯",
        aliases: &[],
    },
    Emoji {
        shortcode: "lion",
        glyph: "🦁",
        aliases: &[],
    },
    Emoji {
        shortcode: "cow",
        glyph: "🐮",
        aliases: &[],
    },
    Emoji {
        shortcode: "pig",
        glyph: "🐷",
        aliases: &[],
    },
    Emoji {
        shortcode: "frog",
        glyph: "🐸",
        aliases: &[],
    },
    Emoji {
        shortcode: "monkey_face",
        glyph: "🐵",
        aliases: &["monkey"],
    },
    Emoji {
        shortcode: "see_no_evil",
        glyph: "🙈",
        aliases: &[],
    },
    Emoji {
        shortcode: "hear_no_evil",
        glyph: "🙉",
        aliases: &[],
    },
    Emoji {
        shortcode: "speak_no_evil",
        glyph: "🙊",
        aliases: &[],
    },
    Emoji {
        shortcode: "chicken",
        glyph: "🐔",
        aliases: &[],
    },
    Emoji {
        shortcode: "penguin",
        glyph: "🐧",
        aliases: &[],
    },
    Emoji {
        shortcode: "bird",
        glyph: "🐦",
        aliases: &[],
    },
    Emoji {
        shortcode: "eagle",
        glyph: "🦅",
        aliases: &[],
    },
    Emoji {
        shortcode: "owl",
        glyph: "🦉",
        aliases: &[],
    },
    Emoji {
        shortcode: "duck",
        glyph: "🦆",
        aliases: &[],
    },
    Emoji {
        shortcode: "unicorn",
        glyph: "🦄",
        aliases: &[],
    },
    Emoji {
        shortcode: "bee",
        glyph: "🐝",
        aliases: &["honeybee"],
    },
    Emoji {
        shortcode: "butterfly",
        glyph: "🦋",
        aliases: &[],
    },
    Emoji {
        shortcode: "snail",
        glyph: "🐌",
        aliases: &["slow"],
    },
    Emoji {
        shortcode: "turtle",
        glyph: "🐢",
        aliases: &[],
    },
    Emoji {
        shortcode: "snake",
        glyph: "🐍",
        aliases: &["python"],
    },
    Emoji {
        shortcode: "octopus",
        glyph: "🐙",
        aliases: &[],
    },
    Emoji {
        shortcode: "whale",
        glyph: "🐳",
        aliases: &[],
    },
    Emoji {
        shortcode: "dolphin",
        glyph: "🐬",
        aliases: &[],
    },
    Emoji {
        shortcode: "shark",
        glyph: "🦈",
        aliases: &[],
    },
    Emoji {
        shortcode: "crab",
        glyph: "🦀",
        aliases: &["rust"],
    },
    Emoji {
        shortcode: "lobster",
        glyph: "🦞",
        aliases: &[],
    },
    Emoji {
        shortcode: "shrimp",
        glyph: "🦐",
        aliases: &[],
    },
    Emoji {
        shortcode: "t-rex",
        glyph: "🦖",
        aliases: &["dino"],
    },
    Emoji {
        shortcode: "dragon",
        glyph: "🐉",
        aliases: &[],
    },
    Emoji {
        shortcode: "paw_prints",
        glyph: "🐾",
        aliases: &[],
    },
    Emoji {
        shortcode: "coffee",
        glyph: "☕",
        aliases: &["cafe"],
    },
    Emoji {
        shortcode: "tea",
        glyph: "🍵",
        aliases: &["matcha"],
    },
    Emoji {
        shortcode: "beer",
        glyph: "🍺",
        aliases: &[],
    },
    Emoji {
        shortcode: "beers",
        glyph: "🍻",
        aliases: &["cheers"],
    },
    Emoji {
        shortcode: "wine_glass",
        glyph: "🍷",
        aliases: &["wine"],
    },
    Emoji {
        shortcode: "cocktail",
        glyph: "🍸",
        aliases: &[],
    },
    Emoji {
        shortcode: "champagne",
        glyph: "🍾",
        aliases: &[],
    },
    Emoji {
        shortcode: "pizza",
        glyph: "🍕",
        aliases: &[],
    },
    Emoji {
        shortcode: "hamburger",
        glyph: "🍔",
        aliases: &["burger"],
    },
    Emoji {
        shortcode: "fries",
        glyph: "🍟",
        aliases: &[],
    },
    Emoji {
        shortcode: "taco",
        glyph: "🌮",
        aliases: &[],
    },
    Emoji {
        shortcode: "burrito",
        glyph: "🌯",
        aliases: &[],
    },
    Emoji {
        shortcode: "sushi",
        glyph: "🍣",
        aliases: &[],
    },
    Emoji {
        shortcode: "ramen",
        glyph: "🍜",
        aliases: &["noodles"],
    },
    Emoji {
        shortcode: "curry",
        glyph: "🍛",
        aliases: &[],
    },
    Emoji {
        shortcode: "bento",
        glyph: "🍱",
        aliases: &[],
    },
    Emoji {
        shortcode: "rice",
        glyph: "🍚",
        aliases: &[],
    },
    Emoji {
        shortcode: "bread",
        glyph: "🍞",
        aliases: &[],
    },
    Emoji {
        shortcode: "croissant",
        glyph: "🥐",
        aliases: &[],
    },
    Emoji {
        shortcode: "bagel",
        glyph: "🥯",
        aliases: &[],
    },
    Emoji {
        shortcode: "pancakes",
        glyph: "🥞",
        aliases: &[],
    },
    Emoji {
        shortcode: "egg",
        glyph: "🥚",
        aliases: &[],
    },
    Emoji {
        shortcode: "cheese",
        glyph: "🧀",
        aliases: &[],
    },
    Emoji {
        shortcode: "salad",
        glyph: "🥗",
        aliases: &[],
    },
    Emoji {
        shortcode: "avocado",
        glyph: "🥑",
        aliases: &[],
    },
    Emoji {
        shortcode: "apple",
        glyph: "🍎",
        aliases: &[],
    },
    Emoji {
        shortcode: "green_apple",
        glyph: "🍏",
        aliases: &[],
    },
    Emoji {
        shortcode: "banana",
        glyph: "🍌",
        aliases: &[],
    },
    Emoji {
        shortcode: "grapes",
        glyph: "🍇",
        aliases: &[],
    },
    Emoji {
        shortcode: "strawberry",
        glyph: "🍓",
        aliases: &[],
    },
    Emoji {
        shortcode: "watermelon",
        glyph: "🍉",
        aliases: &[],
    },
    Emoji {
        shortcode: "peach",
        glyph: "🍑",
        aliases: &[],
    },
    Emoji {
        shortcode: "cherries",
        glyph: "🍒",
        aliases: &["cherry"],
    },
    Emoji {
        shortcode: "lemon",
        glyph: "🍋",
        aliases: &[],
    },
    Emoji {
        shortcode: "mango",
        glyph: "🥭",
        aliases: &[],
    },
    Emoji {
        shortcode: "pineapple",
        glyph: "🍍",
        aliases: &[],
    },
    Emoji {
        shortcode: "coconut",
        glyph: "🥥",
        aliases: &[],
    },
    Emoji {
        shortcode: "birthday",
        glyph: "🎂",
        aliases: &["cake"],
    },
    Emoji {
        shortcode: "shortcake",
        glyph: "🍰",
        aliases: &[],
    },
    Emoji {
        shortcode: "cupcake",
        glyph: "🧁",
        aliases: &[],
    },
    Emoji {
        shortcode: "cookie",
        glyph: "🍪",
        aliases: &[],
    },
    Emoji {
        shortcode: "doughnut",
        glyph: "🍩",
        aliases: &["donut"],
    },
    Emoji {
        shortcode: "chocolate_bar",
        glyph: "🍫",
        aliases: &["chocolate"],
    },
    Emoji {
        shortcode: "ice_cream",
        glyph: "🍨",
        aliases: &[],
    },
    Emoji {
        shortcode: "popcorn",
        glyph: "🍿",
        aliases: &[],
    },
    Emoji {
        shortcode: "hot_pepper",
        glyph: "🌶️",
        aliases: &["spicy"],
    },
    Emoji {
        shortcode: "garlic",
        glyph: "🧄",
        aliases: &[],
    },
    Emoji {
        shortcode: "honey_pot",
        glyph: "🍯",
        aliases: &["honey"],
    },
    Emoji {
        shortcode: "fork_and_knife",
        glyph: "🍴",
        aliases: &["food"],
    },
    Emoji {
        shortcode: "airplane",
        glyph: "✈️",
        aliases: &["flight", "travel"],
    },
    Emoji {
        shortcode: "car",
        glyph: "🚗",
        aliases: &[],
    },
    Emoji {
        shortcode: "bike",
        glyph: "🚲",
        aliases: &["bicycle"],
    },
    Emoji {
        shortcode: "train",
        glyph: "🚆",
        aliases: &[],
    },
    Emoji {
        shortcode: "ship",
        glyph: "🚢",
        aliases: &["boat"],
    },
    Emoji {
        shortcode: "anchor",
        glyph: "⚓",
        aliases: &[],
    },
    Emoji {
        shortcode: "house",
        glyph: "🏠",
        aliases: &["home"],
    },
    Emoji {
        shortcode: "office",
        glyph: "🏢",
        aliases: &[],
    },
    Emoji {
        shortcode: "camping",
        glyph: "🏕️",
        aliases: &[],
    },
    Emoji {
        shortcode: "tent",
        glyph: "⛺",
        aliases: &[],
    },
    Emoji {
        shortcode: "stadium",
        glyph: "🏟️",
        aliases: &[],
    },
    Emoji {
        shortcode: "soccer",
        glyph: "⚽",
        aliases: &[],
    },
    Emoji {
        shortcode: "basketball",
        glyph: "🏀",
        aliases: &[],
    },
    Emoji {
        shortcode: "football",
        glyph: "🏈",
        aliases: &[],
    },
    Emoji {
        shortcode: "baseball",
        glyph: "⚾",
        aliases: &[],
    },
    Emoji {
        shortcode: "tennis",
        glyph: "🎾",
        aliases: &[],
    },
    Emoji {
        shortcode: "golf",
        glyph: "⛳",
        aliases: &[],
    },
    Emoji {
        shortcode: "video_game",
        glyph: "🎮",
        aliases: &["gaming", "game"],
    },
    Emoji {
        shortcode: "joystick",
        glyph: "🕹️",
        aliases: &[],
    },
    Emoji {
        shortcode: "game_die",
        glyph: "🎲",
        aliases: &["dice"],
    },
    Emoji {
        shortcode: "chess_pawn",
        glyph: "♟️",
        aliases: &["chess"],
    },
    Emoji {
        shortcode: "art",
        glyph: "🎨",
        aliases: &["palette", "design"],
    },
    Emoji {
        shortcode: "clapper",
        glyph: "🎬",
        aliases: &["movie", "film"],
    },
    Emoji {
        shortcode: "microphone",
        glyph: "🎤",
        aliases: &["mic"],
    },
    Emoji {
        shortcode: "headphones",
        glyph: "🎧",
        aliases: &["music"],
    },
    Emoji {
        shortcode: "musical_note",
        glyph: "🎵",
        aliases: &[],
    },
    Emoji {
        shortcode: "notes",
        glyph: "🎶",
        aliases: &[],
    },
    Emoji {
        shortcode: "guitar",
        glyph: "🎸",
        aliases: &[],
    },
    Emoji {
        shortcode: "piano",
        glyph: "🎹",
        aliases: &[],
    },
    Emoji {
        shortcode: "drum",
        glyph: "🥁",
        aliases: &[],
    },
    Emoji {
        shortcode: "camera",
        glyph: "📷",
        aliases: &["photo"],
    },
    Emoji {
        shortcode: "tv",
        glyph: "📺",
        aliases: &[],
    },
    Emoji {
        shortcode: "radio",
        glyph: "📻",
        aliases: &[],
    },
    Emoji {
        shortcode: "gift",
        glyph: "🎁",
        aliases: &["present"],
    },
    Emoji {
        shortcode: "balloon",
        glyph: "🎈",
        aliases: &[],
    },
    Emoji {
        shortcode: "ribbon",
        glyph: "🎀",
        aliases: &[],
    },
    Emoji {
        shortcode: "ticket",
        glyph: "🎫",
        aliases: &[],
    },
    Emoji {
        shortcode: "triangular_flag_on_post",
        glyph: "🚩",
        aliases: &["flag", "red_flag"],
    },
    Emoji {
        shortcode: "checkered_flag",
        glyph: "🏁",
        aliases: &["finish"],
    },
    Emoji {
        shortcode: "white_flag",
        glyph: "🏳️",
        aliases: &[],
    },
    Emoji {
        shortcode: "rainbow_flag",
        glyph: "🏳️‍🌈",
        aliases: &["pride"],
    },
    Emoji {
        shortcode: "pirate_flag",
        glyph: "🏴‍☠️",
        aliases: &["pirate"],
    },
    Emoji {
        shortcode: "umbrella",
        glyph: "☂️",
        aliases: &[],
    },
    Emoji {
        shortcode: "eyeglasses",
        glyph: "👓",
        aliases: &["glasses"],
    },
    Emoji {
        shortcode: "backpack",
        glyph: "🎒",
        aliases: &[],
    },
    Emoji {
        shortcode: "luggage",
        glyph: "🧳",
        aliases: &[],
    },
    Emoji {
        shortcode: "candle",
        glyph: "🕯️",
        aliases: &[],
    },
    Emoji {
        shortcode: "flashlight",
        glyph: "🔦",
        aliases: &[],
    },
    Emoji {
        shortcode: "pill",
        glyph: "💊",
        aliases: &["medicine"],
    },
    Emoji {
        shortcode: "stethoscope",
        glyph: "🩺",
        aliases: &["doctor"],
    },
    Emoji {
        shortcode: "bandaid",
        glyph: "🩹",
        aliases: &[],
    },
    Emoji {
        shortcode: "dna",
        glyph: "🧬",
        aliases: &[],
    },
    Emoji {
        shortcode: "atom",
        glyph: "⚛️",
        aliases: &[],
    },
    Emoji {
        shortcode: "scales",
        glyph: "⚖️",
        aliases: &["balance"],
    },
    Emoji {
        shortcode: "credit_card",
        glyph: "💳",
        aliases: &[],
    },
    Emoji {
        shortcode: "receipt",
        glyph: "🧾",
        aliases: &[],
    },
    Emoji {
        shortcode: "shopping_cart",
        glyph: "🛒",
        aliases: &["cart"],
    },
];

pub fn is_shortcode_char(c: char) -> bool {
    c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | '+')
}

pub fn lookup(shortcode: &str) -> Option<&'static Emoji> {
    if shortcode.is_empty() {
        return None;
    }
    let needle = shortcode.to_ascii_lowercase();
    CATALOG
        .iter()
        .find(|entry| entry.shortcode == needle || entry.aliases.contains(&needle.as_str()))
}

pub fn suggest(query: &str, limit: usize) -> Vec<&'static Emoji> {
    if limit == 0 {
        return Vec::new();
    }
    let needle = query.trim().to_ascii_lowercase();
    if needle.is_empty() {
        return CATALOG.iter().take(limit).collect();
    }
    let mut ranked: Vec<(u8, usize, usize, &'static Emoji)> = CATALOG
        .iter()
        .enumerate()
        .filter_map(|(index, entry)| {
            score(entry, &needle).map(|(tier, name_len)| (tier, name_len, index, entry))
        })
        .collect();
    ranked.sort_by_key(|&(tier, name_len, index, _)| (tier, name_len, index));
    ranked
        .into_iter()
        .take(limit)
        .map(|(_, _, _, entry)| entry)
        .collect()
}

fn score(entry: &Emoji, needle: &str) -> Option<(u8, usize)> {
    if entry.shortcode == needle {
        return Some((0, entry.shortcode.len()));
    }
    if entry.aliases.contains(&needle) {
        return Some((1, needle.len()));
    }
    if entry.shortcode.starts_with(needle) {
        return Some((2, entry.shortcode.len()));
    }
    if let Some(len) = entry
        .aliases
        .iter()
        .filter(|&&alias| alias.starts_with(needle))
        .map(|alias| alias.len())
        .min()
    {
        return Some((3, len));
    }
    if matches_word_start(entry.shortcode, needle) {
        return Some((4, entry.shortcode.len()));
    }
    if let Some(len) = entry
        .aliases
        .iter()
        .filter(|&&alias| matches_word_start(alias, needle))
        .map(|alias| alias.len())
        .min()
    {
        return Some((5, len));
    }
    if entry.shortcode.contains(needle) {
        return Some((6, entry.shortcode.len()));
    }
    entry
        .aliases
        .iter()
        .filter(|&&alias| alias.contains(needle))
        .map(|alias| alias.len())
        .min()
        .map(|len| (7, len))
}

fn matches_word_start(name: &str, needle: &str) -> bool {
    name.split(['_', '-']).any(|part| part.starts_with(needle))
}
