//! Everyday commands that need no AI: closing a tab, scrolling, opening a site, searching. They happen at once.
//! Only a whole sentence that means exactly one thing counts. Everything else goes to the AI.

use crate::json::{object, text, Json};

const SITES: [(&str, &str, &[&str]); 24] = [
    ("youtube.com", "https://www.youtube.com/results?search_query=", &["youtube", "you tube", "ютуб", "ютубе", "ютюб", "ютьюб", "ютубчик"]),
    ("google.com", "https://www.google.com/search?q=", &["google", "гугл", "гугле"]),
    ("mail.google.com", "", &["gmail", "g mail", "джимейл", "гмейл"]),
    ("docs.google.com", "", &["google docs", "гугл докс"]),
    ("drive.google.com", "", &["google drive", "гугл диск"]),
    ("maps.google.com", "https://www.google.com/maps/search/", &["google maps", "гугл карты"]),
    ("translate.google.com", "", &["google translate", "гугл переводчик"]),
    ("chatgpt.com", "", &["chatgpt", "chat gpt", "чат гпт", "чатгпт"]),
    ("claude.ai", "", &["claude website", "сайт клод"]),
    ("github.com", "https://github.com/search?q=", &["github", "git hub", "гитхаб"]),
    ("wikipedia.org", "https://en.wikipedia.org/w/index.php?search=", &["wikipedia", "википедия", "википедию", "википедии"]),
    ("netflix.com", "", &["netflix", "нетфликс"]),
    ("instagram.com", "", &["instagram", "инстаграм", "инсту"]),
    ("facebook.com", "", &["facebook", "фейсбук"]),
    ("x.com", "", &["twitter", "твиттер"]),
    ("reddit.com", "https://www.reddit.com/search/?q=", &["reddit", "реддит"]),
    ("tiktok.com", "", &["tiktok", "tik tok", "тикток", "тик ток"]),
    ("amazon.com", "https://www.amazon.com/s?k=", &["amazon", "амазон"]),
    ("pinterest.com", "", &["pinterest", "пинтерест"]),
    ("twitch.tv", "", &["twitch", "твич"]),
    ("linkedin.com", "", &["linkedin", "linked in", "линкедин"]),
    ("yandex.ru", "https://yandex.ru/search/?text=", &["yandex", "яндекс", "яндексе"]),
    ("vk.com", "", &["вконтакте", "вк"]),
    ("kinopoisk.ru", "", &["kinopoisk", "кинопоиск"]),
];

/// In a browser only. Elsewhere the same keys may close a window or do something else.
const TABS: [(&str, &[&str]); 8] = [
    ("cmd+w", &["close this tab", "close the tab", "close tab", "close current tab", "close the current tab", "закрой эту вкладку", "закрой вкладку", "закрой текущую вкладку", "закрыть вкладку"]),
    ("cmd+t", &["new tab", "open a new tab", "open new tab", "новая вкладка", "новую вкладку", "открой новую вкладку"]),
    ("cmd+shift+t", &["reopen the tab", "reopen that tab", "reopen the last tab", "reopen closed tab", "reopen the closed tab", "верни вкладку", "верни закрытую вкладку", "открой закрытую вкладку"]),
    ("cmd+[", &["go back", "previous page", "go to the previous page", "вернись назад", "иди назад", "перейди назад", "предыдущая страница"]),
    ("cmd+]", &["go forward", "next page", "перейди вперед", "иди вперед"]),
    ("cmd+r", &["refresh", "refresh page", "refresh the page", "refresh this page", "reload the page", "reload this page", "reload page", "обнови страницу", "обнови эту страницу"]),
    ("ctrl+tab", &["next tab", "go to the next tab", "следующая вкладка", "следующую вкладку", "открой следующую вкладку"]),
    ("ctrl+shift+tab", &["previous tab", "go to the previous tab", "предыдущая вкладка", "предыдущую вкладку", "открой предыдущую вкладку"]),
];

const SCROLLS: [(f64, &[&str]); 4] = [
    (650.0, &["scroll down", "scroll down a bit", "scroll down a little", "scroll down more", "листай вниз", "пролистай вниз", "прокрути вниз", "листай ниже", "листай дальше", "прокрути страницу вниз"]),
    (-650.0, &["scroll up", "scroll up a bit", "scroll up a little", "scroll up more", "листай вверх", "пролистай вверх", "прокрути вверх", "листай выше", "прокрути страницу вверх"]),
    (30000.0, &["scroll to the bottom", "scroll all the way down", "пролистай в самый низ", "листай в самый низ"]),
    (-30000.0, &["scroll to the top", "scroll all the way up", "пролистай в самый верх", "листай в самый верх"]),
];

const VOLUME: [(&str, &[&str]); 3] = [
    ("louder", &["volume up", "turn it up", "turn up the volume", "turn the volume up", "louder", "make it louder", "громче", "сделай громче", "погромче", "сделай погромче"]),
    ("quieter", &["volume down", "turn it down", "turn down the volume", "turn the volume down", "quieter", "make it quieter", "тише", "сделай тише", "потише", "сделай потише"]),
    ("mute", &["mute", "mute the sound", "mute the volume", "unmute", "выключи звук", "включи звук"]),
];
/// Only while something plays, because the same key starts music when nothing does.
const PAUSE: [&str; 14] = [
    "pause", "pause it", "pause this", "pause the video", "pause this video", "pause the music", "pause the song", "pause video", "pause music",
    "пауза", "поставь на паузу", "поставь видео на паузу", "останови видео", "останови музыку",
];

fn plain(heard: &str) -> Vec<String> {
    let lower = heard.to_lowercase().replace('’', "'").replace('ё', "е");
    let mut words: Vec<String> = lower.split(|c: char| !(c.is_alphanumeric() || c == '\'' || c == '.' || c == '-' || c == '+')).map(|word| word.trim_matches(['.', '-', '+']).to_string()).filter(|word| !word.is_empty()).collect();
    while words.first().is_some_and(|word| ["please", "can", "could", "you", "okay", "ok", "now", "and", "then", "пожалуйста", "а", "и", "теперь", "можешь"].contains(&word.as_str())) { words.remove(0); }
    while words.last().is_some_and(|word| ["please", "now", "пожалуйста", "сейчас"].contains(&word.as_str())) { words.pop(); }
    words
}

fn site(name: &str) -> Option<&'static (&'static str, &'static str, &'static [&'static str])> {
    SITES.iter().find(|(address, _, names)| names.contains(&name) || *address == name)
}

/// Letters, digits and spaces as a web address wants them.
fn encoded(words: &str) -> String {
    words.bytes().map(|byte| match byte { b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' => (byte as char).to_string(), b' ' => "+".into(), _ => format!("%{byte:02X}") }).collect()
}

/// Words to search for. None when they hold a second task or point at something only the screen tells.
fn wanted(words: &[String]) -> Option<String> {
    const MORE: [&str; 44] = [
        "click", "open", "play", "write", "send", "tell", "press", "show", "download", "turn", "then", "close", "copy", "type", "save", "put", "watch", "me", "this", "that", "it", "them",
        "нажми", "открой", "включи", "напиши", "отправь", "скачай", "покажи", "потом", "закрой", "запиши", "поставь", "выбери", "мне", "это", "этот", "эту", "ее", "его", "их", "here", "first", "первое",
    ];
    (!words.is_empty() && words.len() <= 12 && !words.iter().any(|word| MORE.contains(&word.as_str()))).then(|| words.join(" "))
}

fn search(place: &str, words: &[String]) -> Option<String> {
    let (_, address, _) = site(place)?;
    if address.is_empty() { return None }
    Some(format!("{address}{}", encoded(&wanted(words)?)))
}

/// The web address when all that was asked is to open a site or to search on one.
fn address(words: &[String]) -> Option<String> {
    let strip = |words: &[String], starts: &[&str]| starts.iter().find_map(|start| {
        let start: Vec<&str> = start.split(' ').collect();
        (words.len() > start.len() && words.iter().zip(&start).all(|(a, b)| a == b)).then(|| words[start.len()..].to_vec())
    });
    const OPEN: [&str; 14] = ["open up", "open the", "open me", "open", "go to the", "go to", "открой мне", "открой сайт", "открой", "зайди на", "зайди в", "перейди на", "запусти", "launch"];
    const FIND: [&str; 12] = ["search for", "search", "look up", "look for", "find me", "find", "найди мне", "найди", "поищи", "ищи", "загугли", "google"];
    // "Open YouTube and search for cats"
    if let Some(rest) = strip(words, &OPEN) {
        if let Some((address, _, _)) = site(&rest.join(" ")) { return Some(format!("https://{address}")) }
        for at in 1..rest.len().min(3) {
            if !["and", "и"].contains(&rest[at].as_str()) { continue }
            return search(&rest[..at].join(" "), &strip(&rest[at + 1..], &FIND)?);
        }
        // "Open openai.com"
        let [name] = rest.as_slice() else { return None };
        let parts: Vec<&str> = name.split('.').collect();
        let good = parts.len() > 1 && parts.iter().all(|part| !part.is_empty() && part.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')) && ["com", "org", "net", "ru", "kz", "io", "ai", "dev", "edu", "tv", "me", "app", "co", "uk", "de", "gov"].contains(parts.last()?);
        return good.then(|| format!("https://{name}"));
    }
    if words.first().is_some_and(|word| word == "google" || word == "загугли") { return search("google", strip(words, &["google", "загугли"])?.strip_prefix(&["for".to_string()][..]).unwrap_or(&words[1..])) }
    let rest = strip(words, &FIND)?;
    // "Search YouTube for cats", "найди в ютубе котиков"
    let from = usize::from(rest.len() > 2 && ["on", "в", "на"].contains(&rest[0].as_str()));
    if rest.len() > from + 1 && site(&rest[from]).is_some() {
        let next = from + 1;
        if rest[next] == "for" { return search(&rest[from], &rest[next + 1..]) }
        if from == 1 { return search(&rest[from], &rest[next..]) }
    }
    // "Search for cats on YouTube"
    let count = rest.len();
    if count > 2 && ["on", "in", "в", "на"].contains(&rest[count - 2].as_str()) { return search(&rest[count - 1], &rest[..count - 2]) }
    None
}

/// What to do at once: {"kind":"keys","keys"}, {"kind":"scroll","down"}, {"kind":"go","address"} or {"kind":"sound","what"}.
/// `browser` tells whether a browser is in front, `playing` whether the Mac is playing sound.
pub fn quick(heard: &str, browser: bool, playing: bool) -> Option<Json> {
    let words = plain(heard);
    if words.is_empty() || words.len() > 18 { return None }
    let whole = words.join(" ");
    let whole = whole.as_str();
    if browser {
        if let Some((keys, _)) = TABS.iter().find(|(_, said)| said.contains(&whole)) { return Some(object([("kind", text("keys")), ("keys", text(*keys))])) }
    }
    if let Some((down, _)) = SCROLLS.iter().find(|(_, said)| said.contains(&whole)) { return Some(object([("kind", text("scroll")), ("down", Json::Num(*down))])) }
    if let Some((what, _)) = VOLUME.iter().find(|(_, said)| said.contains(&whole)) { return Some(object([("kind", text("sound")), ("what", text(*what))])) }
    if playing && PAUSE.contains(&whole) { return Some(object([("kind", text("sound")), ("what", text("pause"))])) }
    address(&words).map(|address| object([("kind", text("go")), ("address", text(address))]))
}
