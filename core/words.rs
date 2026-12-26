//! Works out what was said: Jarvis's name, short replies, which model, and where a big job may run.

/// Lower case, straight apostrophes, and "ё" as "е", which is how it is mostly written.
fn plain_case(text: &str) -> String {
    text.to_lowercase().replace('’', "'").replace('ё', "е")
}

pub fn is_newline(c: char) -> bool {
    matches!(c, '\n' | '\r' | '\u{b}' | '\u{c}' | '\u{85}' | '\u{2028}' | '\u{2029}')
}

fn is_punctuation(c: char) -> bool {
    matches!(c, '!'..='#' | '%'..='*' | ','..='/' | ':' | ';' | '?' | '@' | '['..=']' | '_' | '{' | '}' | '¡' | '§' | '«' | '¶' | '·' | '»' | '¿'
        | '\u{2010}'..='\u{2027}' | '\u{2030}'..='\u{2043}' | '\u{2045}'..='\u{2051}' | '\u{2053}'..='\u{205E}'
        | '\u{3001}'..='\u{3003}' | '\u{3008}'..='\u{3011}' | '\u{3014}'..='\u{301F}' | '\u{FF01}' | '\u{FF0C}' | '\u{FF0E}' | '\u{FF1A}' | '\u{FF1B}' | '\u{FF1F}')
}

/// The name itself, wherever it is said. In 42 recordings with 14 voices the Mac wrote it correctly 38 times.
const NAMES: [&str; 9] = ["jarvis", "jarvis's", "jarviss", "jarvus", "джарвис", "жарвис", "джарвиз", "джарвес", "джервис"];
/// What it may write instead. These are also other people's names or words, so they count only as the first thing
/// said, or after a word like "hey".
const SOUNDS_LIKE: [&str; 11] = ["jvis", "jaris", "javis", "yardis", "jervis", "jarvas", "jarves", "charvis", "yarvis", "jarvey", "ярвис"];
/// "Hey" itself is sometimes written as "play" or "pay".
const CALLS: [&str; 11] = ["привет", "слушай", "так", "hey", "hi", "ok", "okay", "play", "pay", "hello", "эй"];

fn spoken_words(heard: &str) -> Vec<(usize, usize, String)> {
    let part = |c: char| c.is_alphabetic() || c == '\'';
    let (mut words, mut at) = (Vec::new(), 0);
    while let Some(found) = heard[at..].find(part) {
        let start = at + found;
        let end = heard[start..].find(|c| !part(c)).map_or(heard.len(), |length| start + length);
        words.push((start, end, heard[start..end].to_lowercase()));
        at = end;
    }
    words
}

/// What follows Jarvis's name, or None when the name wasn't said. Empty means only the name was said.
/// `learned` holds what the engine wrote when this person said the name. `name` is what the person calls it.
pub fn after_name(heard: &str, learned: &[&str], name: &str) -> Option<String> {
    let words = spoken_words(heard);
    if !is_first_name(name) { return after_other_name(heard, &words, learned, name) }
    let rest = |end: usize| Some(heard[end..].trim_matches(|c: char| c.is_whitespace() || is_punctuation(c)).to_string());
    if let Some((_, end, _)) = words.iter().find(|(_, _, word)| NAMES.contains(&word.as_str())) { return rest(*end) }
    // The name, cut off.
    if words.len() == 1 && ["jar", "jarv", "джар", "джарв"].contains(&words[0].2.as_str()) { return Some(String::new()) }
    for start in starts(&words) {
        let from = &words[start..];
        if let Some(end) = after_learned(from, learned) { return rest(end) }
        if let Some((_, end, word)) = from.first() {
            if SOUNDS_LIKE.contains(&word.as_str()) { return rest(*end) }
        }
    }
    None
}

/// The name may stand first, or after a word like "hey".
fn starts(words: &[(usize, usize, String)]) -> [usize; 2] {
    [0, usize::from(words.first().is_some_and(|(_, _, word)| CALLS.contains(&word.as_str())))]
}

fn after_learned(from: &[(usize, usize, String)], learned: &[&str]) -> Option<usize> {
    learned.iter().map(|name| spoken_words(name)).find(|name| !name.is_empty() && name.len() <= from.len() && name.iter().zip(from).all(|(a, b)| a.2 == b.2)).map(|name| from[name.len() - 1].1)
}

/// The name it came with, whose misspellings are known from recordings.
fn is_first_name(name: &str) -> bool {
    ["", "jarvis", "джарвис"].contains(&name.trim().to_lowercase().as_str())
}

/// Roughly how a name sounds, in one spelling for both alphabets: "Макс" and "Max" are the same, and so are "Maga" and "Мага".
fn sound(name: &str) -> String {
    let mut latin = String::new();
    for c in plain_case(name).chars().filter(|c| c.is_alphabetic()) {
        latin.push_str(match c {
            'а' => "a", 'б' => "b", 'в' => "v", 'г' => "g", 'д' => "d", 'е' | 'э' => "e", 'ж' => "zh", 'з' => "z", 'и' | 'й' | 'ы' => "i", 'к' => "k", 'л' => "l", 'м' => "m", 'н' => "n",
            'о' => "o", 'п' => "p", 'р' => "r", 'с' => "s", 'т' => "t", 'у' => "u", 'ф' => "f", 'х' => "h", 'ц' => "ts", 'ч' => "ch", 'ш' | 'щ' => "sh", 'ю' => "iu", 'я' => "ia", 'ъ' | 'ь' => "",
            'é' | 'è' | 'ê' | 'ë' => "e", 'á' | 'à' | 'â' | 'ä' => "a", 'ó' | 'ö' | 'ô' => "o", 'ú' | 'ü' | 'û' => "u", 'í' | 'ï' | 'î' => "i",
            other => { latin.push(other); continue }
        });
    }
    for (from, to) in [("dzh", "j"), ("ph", "f"), ("ch", "4"), ("ck", "k"), ("ce", "se"), ("ci", "si"), ("cy", "si"), ("c", "k"), ("4", "ch"), ("qu", "kv"), ("q", "k"), ("x", "ks"), ("w", "v"), ("ee", "i"), ("oo", "u"), ("y", "i")] {
        latin = latin.replace(from, to);
    }
    let mut out = String::new();
    for c in latin.chars() { if !out.ends_with(c) { out.push(c) } }
    out
}

/// How many letters must change to turn one word into the other.
fn distance(a: &str, b: &str) -> usize {
    let b: Vec<char> = b.chars().collect();
    let mut row: Vec<usize> = (0..=b.len()).collect();
    for (i, x) in a.chars().enumerate() {
        let mut corner = i;
        row[0] = i + 1;
        for (j, y) in b.iter().enumerate() {
            let next = (corner + usize::from(x != *y)).min(row[j] + 1).min(row[j + 1] + 1);
            corner = row[j + 1];
            row[j + 1] = next;
        }
    }
    row[b.len()]
}

/// Whether the engine may have meant the name. The shorter it is, the closer it must be, or everyday words would wake Jarvis.
fn close(heard: &str, name: &str, letters: usize) -> bool {
    let bones = |text: &str| text.chars().filter(|c| !"aeiou".contains(*c)).collect::<String>();
    let (apart, length) = (distance(heard, name), name.chars().count().min(letters));
    apart == 0 || length >= 4 && (apart == 1 && bones(heard) == bones(name) || heard.strip_suffix('s') == Some(name))
        || length >= 6 && apart == 1 || length >= 7 && apart == 2 && heard.chars().next() == name.chars().next()
}

/// A name the person chose. Said clearly it counts anywhere; something close to it only at the start.
fn after_other_name(heard: &str, words: &[(usize, usize, String)], learned: &[&str], name: &str) -> Option<String> {
    let rest = |end: usize| Some(heard[end..].trim_matches(|c: char| c.is_whitespace() || is_punctuation(c)).to_string());
    let (target, parts) = (sound(name), spoken_words(name).len());
    if target.is_empty() { return None }
    let joined = |from: usize, count: usize| (from + count <= words.len()).then(|| sound(&words[from..from + count].iter().map(|word| word.2.as_str()).collect::<String>()));
    for start in 0..words.len() {
        if joined(start, parts).is_some_and(|said| said == target) { return rest(words[start + parts - 1].1) }
    }
    for start in starts(words) {
        if let Some(end) = after_learned(&words[start.min(words.len())..], learned) { return rest(end) }
        // An unusual name may come out as one word more or less.
        for count in [parts, parts + 1, parts - 1] {
            if count > 0 && joined(start, count).is_some_and(|said| close(&said, &target, name.chars().filter(|c| c.is_alphabetic()).count())) { return rest(words[start + count - 1].1) }
        }
    }
    None
}

/// The name as it will be used, or why it can't be one.
pub fn check_name(name: &str) -> Result<String, &'static str> {
    let name = name.split_whitespace().collect::<Vec<_>>().join(" ");
    let (words, letters) = (spoken_words(&name), name.chars().filter(|c| c.is_alphabetic()).count());
    if letters == 0 { return Err("Type a name first.") }
    if name.chars().any(|c| !(c.is_alphabetic() || c == ' ' || c == '-' || c == '\'')) { return Err("Use letters only, because the name is recognised by its sound.") }
    if letters < 3 { return Err("That is too short to hear reliably. Use at least three letters.") }
    if letters > 24 || words.len() > 3 { return Err("That is too long. Use one to three short words.") }
    if short_reply(&name) != "request" || words.len() == 1 && (EVERYDAY.contains(&words[0].2.as_str()) || CALLS.contains(&words[0].2.as_str()) || OPEN_ENDED.contains(&words[0].2.as_str())) {
        return Err("People say that all the time, so it would wake up by mistake. Pick a rarer name.")
    }
    Ok(name)
}

const EVERYDAY: [&str; 30] = [
    "the", "a", "i", "it", "is", "this", "that", "that's", "what", "what's", "and", "you", "yes", "no", "so", "hey", "hi", "hello", "open", "okay",
    "ok", "stop", "yeah", "just", "to", "was", "he", "she", "there's", "well",
];

/// Whether what was heard while learning may stand for the name. Everyday words may not, or Jarvis would wake all the time.
pub fn can_learn(heard: &str) -> Option<String> {
    let mut words: Vec<String> = spoken_words(heard).into_iter().map(|word| word.2).collect();
    if words.len() > 1 && CALLS.contains(&words[0].as_str()) { words.remove(0); }
    // Said twice in one go counts once.
    if words.len() == 2 && words[0] == words[1] { words.pop(); }
    let fits = match words.len() {
        1 => words[0].chars().count() >= 4 && !EVERYDAY.contains(&words[0].as_str()),
        2 | 3 => words.iter().any(|word| word.chars().count() >= 4 && !EVERYDAY.contains(&word.as_str())) && words.iter().map(|word| word.chars().count()).sum::<usize>() >= 7,
        _ => false,
    };
    (fits && short_reply(heard) == "request").then(|| words.join(" "))
}

/// Short replies that steer Jarvis itself. Only a whole phrase counts, never a word inside a request.
pub fn short_reply(heard: &str) -> &'static str {
    let plain: String = plain_case(heard).chars().filter(|c| c.is_alphabetic() || c.is_whitespace() || *c == '\'').collect();
    match plain.split_whitespace().collect::<Vec<_>>().join(" ").as_str() {
        "yes" | "yeah" | "yep" | "ok" | "okay" | "allow" | "allow it" | "do it" | "yes do it" | "go ahead" | "да" | "давай" | "разреши" | "да давай" | "конечно" | "ага" | "хорошо" | "да конечно" => "yes",
        "no" | "nope" | "don't" | "don't do it" | "no don't" | "нет" | "не надо" | "нет не надо" | "не нужно" => "no",
        "stop" | "cancel" | "stop it" | "that's all" | "that is all" | "thanks" | "thank you" | "bye" | "goodbye" | "спасибо" | "все спасибо" | "спасибо все" | "на этом все" | "остановись" | "хватит" | "прекрати" | "never mind" | "nevermind" | "стоп" | "отмена" => "stop",
        // The last ones are how macOS may write "stop working" and "go to sleep".
        "stopped working" | "stop work" | "goes to sleep" | "go to sleeping" | "sleep" | "go sleep" | "go to sleep" | "sleep now" | "go to sleep now" | "you can sleep" | "you can go to sleep" | "time to sleep" | "stop working"
        | "спать" | "засыпай сейчас" | "хватит работать" | "перестань работать" | "прекрати работать" | "исчезни" | "отдыхай" | "спокойной ночи" | "ложись спать"
        | "stop working now" | "stop working at all" | "disappear" | "go away" | "good night" | "goodnight" | "спи" | "иди спать" | "усни" | "засыпай" => "sleep",
        _ => "request",
    }
}

const OPEN_ENDED: [&str; 104] = [
    "закрой", "запиши", "что", "чтобы", "мне", "это", "эту", "этот", "с", "к", "по", "для", "не", "как", "а", "но", "потом", "у", "о", "из", "за", "от", "до", "где",
    "покажи", "сделай", "создай", "нажми", "отправь", "запусти",
    "and", "or", "but", "then", "the", "a", "an", "my", "your", "this", "to", "of", "in", "on", "at", "for", "from", "with", "into", "about", "by", "as",
    "is", "are", "was", "that", "which", "if", "when", "because", "so", "not", "don't", "please", "can", "could", "you", "i", "want", "need", "would",
    "open", "close", "write", "type", "find", "click", "press", "show", "make", "create", "build", "send", "delete", "move", "rename", "search", "go",
    "use", "using", "switch", "um", "uh", "like", "me", "it's", "и", "или", "в", "на", "открой", "напиши", "найди", "удали",
];

/// Whether the words so far clearly want more, as in "open" or "write a note to". Jarvis starts early only when they don't.
/// A single word says too little to start on, unless it answers a question.
pub fn unfinished(heard: &str, reply: bool) -> bool {
    let heard = plain_case(heard);
    let words: Vec<&str> = heard.split(|c: char| !(c.is_alphanumeric() || c == '\'')).filter(|word| !word.is_empty()).collect();
    words.last().is_none_or(|word| OPEN_ENDED.contains(word)) || words.len() < 2 && !reply
}

/// The app to open, when opening it is all that was asked. That needs no Claude, so it happens at once.
/// Only a name that fits exactly one app counts. Anything unclear goes to Claude.
pub fn opens_app(heard: &str, apps: &[&str]) -> Option<String> {
    let heard = plain_case(heard);
    let mut words: Vec<&str> = heard.split(|c: char| !(c.is_alphanumeric() || c == '\'' || c == '+')).filter(|word| !word.is_empty()).collect();
    let trim_start = |words: &mut Vec<&str>, extra: &[&str]| while words.first().is_some_and(|word| extra.contains(word)) { words.remove(0); };
    trim_start(&mut words, &["please", "can", "could", "you", "okay", "ok", "now", "then", "and", "пожалуйста", "а", "и", "теперь", "можешь"]);
    if !["open", "launch", "start", "открой", "запусти", "открыть", "открывай", "запустить"].contains(words.first()?) { return None }
    words.remove(0);
    trim_start(&mut words, &["up", "the", "my", "me", "мне", "пожалуйста", "приложение", "программу"]);
    let plain = |name: &str| plain_case(name).chars().filter(|c| c.is_alphanumeric()).collect::<String>();
    if words.ends_with(&["for", "me"]) { words.truncate(words.len() - 2); }
    while words.last().is_some_and(|word| ["please", "now", "пожалуйста", "сейчас"].contains(word)) { words.pop(); }
    // "WhatsApp" is heard as "whats app", so the whole name is tried before leaving "app" off.
    if !apps.iter().any(|app| plain(app) == plain(&words.concat())) && words.last().is_some_and(|word| ["app", "application"].contains(word)) { words.pop(); }
    let wanted = plain(&words.concat());
    if wanted.is_empty() { return None }
    if let Some(app) = apps.iter().find(|app| plain(app) == wanted) { return Some(app.to_string()) }
    // What people call an app, or how its name comes out of the speech engine.
    if let Some((app, _)) = CALLED.iter().find(|(app, names)| names.contains(&wanted.as_str()) && apps.contains(app)) { return Some(app.to_string()) }
    // "Word" and "Chrome" are Microsoft Word and Google Chrome.
    let mut short = apps.iter().filter(|app| ["Microsoft ", "Google ", "Adobe "].iter().any(|maker| app.strip_prefix(maker).is_some_and(|rest| plain(rest) == wanted)));
    let found = short.next()?;
    short.next().is_none().then(|| found.to_string())
}

const CALLED: [(&str, &[&str]); 27] = [
    ("Claude", &["cloud", "claud", "clod", "clawed", "clode", "klaud", "klaude", "clouds", "claudes", "клод", "клода", "клауд", "клоуд", "клот", "плод", "claudeapp"]),
    ("Notes", &["заметки", "заметку", "nodes"]),
    ("Safari", &["сафари"]),
    ("Google Chrome", &["хром", "гуглхром", "crome"]),
    ("Telegram", &["телеграм", "телеграмм", "телегу", "телега"]),
    ("WhatsApp", &["ватсап", "вотсап", "вацап", "ватсапп", "whatsup"]),
    ("Microsoft Word", &["ворд", "майкрософтворд"]),
    ("Microsoft Excel", &["эксель", "ексель"]),
    ("Microsoft PowerPoint", &["поверпоинт", "пауэрпоинт"]),
    ("Calendar", &["календарь"]),
    ("Mail", &["почту", "почта"]),
    ("Music", &["музыку", "музыка"]),
    ("Messages", &["сообщения"]),
    ("System Settings", &["настройки", "настройкимака", "settings", "systempreferences"]),
    ("Calculator", &["калькулятор"]),
    ("Terminal", &["терминал"]),
    ("Spotify", &["спотифай"]),
    ("Obsidian", &["обсидиан"]),
    ("Photos", &["фото", "фотографии"]),
    ("Maps", &["карты"]),
    ("Weather", &["погоду", "погода"]),
    ("Reminders", &["напоминания"]),
    ("Finder", &["файндер", "файлы"]),
    ("Clock", &["часы"]),
    ("App Store", &["апстор", "эпстор"]),
    ("Phone", &["телефон"]),
    ("Preview", &["просмотр"]),
];

/// What steers writing mode instead of being written down. Only a whole phrase counts.
pub fn writing_command(heard: &str) -> &'static str {
    let plain: String = plain_case(heard).chars().filter(|c| c.is_alphabetic() || c.is_whitespace() || *c == '\'').collect();
    match plain.split_whitespace().collect::<Vec<_>>().join(" ").as_str() {
        "stop" | "stop writing" | "stop typing" | "stop dictation" | "stop dictating" | "stop it" | "finish writing" | "finished writing" | "end dictation"
        | "that's all" | "that is all" | "i'm done" | "i am done" | "i'm finished" | "stop now" | "стоп" | "хватит" | "хватит писать" | "перестань писать"
        | "закончи писать" | "прекрати писать" | "остановись" | "это все" | "я закончил" | "я закончила" => "stop",
        "scratch that" | "delete that" | "undo that" | "remove that" | "no delete that" | "удали это" | "сотри это" | "убери это" | "отмени это" => "undo",
        _ => "",
    }
}

/// Joins speech results. After a pause macOS may start its text again from nothing; the earlier part must not be lost.
pub fn join(finished: &str, latest: &str) -> String {
    if finished.is_empty() || latest.starts_with(finished) { latest.into() } else { format!("{finished} {latest}") }
}

// Picking a model by saying so

const CUES: [&str; 16] = [
    "use", "using", "with", "via", "switch to", "switch back to", "change to", "change it to", "go to", "go back to",
    "try", "pick", "select", "используй", "через", "переключись на",
];
const FILLER: [&str; 44] = [
    "i", "want", "to", "you", "please", "can", "could", "now", "for", "this", "that", "it", "job", "task", "one", "work", "the", "and",
    "a", "do", "doing", "okay", "ok", "let's", "lets", "from", "on", "next", "again", "back", "like", "just", "model", "me", "i'd", "would",
    "пожалуйста", "теперь", "сейчас", "для", "этого", "это", "и", "на",
];

struct Word<'a> {
    start: usize,
    end: usize,
    lower: String,
    /// What stands between this word and the one before.
    gap: &'a str,
}

fn split(heard: &str) -> Vec<Word<'_>> {
    let part = |c: char| c.is_alphanumeric() || c == '_';
    let (mut words, mut at) = (Vec::new(), 0);
    while let Some(found) = heard[at..].find(part) {
        let start = at + found;
        let end = heard[start..].find(|c| !part(c)).map_or(heard.len(), |length| start + length);
        words.push(Word { start, end, lower: heard[start..end].to_lowercase(), gap: &heard[at..start] });
        at = end;
    }
    words
}

fn blank(gap: &str) -> bool {
    !gap.is_empty() && gap.chars().all(char::is_whitespace)
}

/// The place after `phrase`, when it stands at `at` with only spaces inside it.
fn phrase(words: &[Word], at: usize, phrase: &str, first: bool) -> Option<usize> {
    let mut next = at;
    for (index, part) in phrase.split(' ').enumerate() {
        let word = words.get(next)?;
        if word.lower != part || !(first && index == 0 || blank(word.gap)) { return None }
        next += 1;
    }
    Some(next)
}

/// The model named, and whether nothing else was asked, so the choice is meant to last.
/// Needs a word like "use" or "switch to" before the name, so "write a haiku" stays a request.
/// `models` holds each id with the names it may be called by.
pub fn model_choice(heard: &str, models: &[(String, Vec<String>)]) -> Option<(String, bool)> {
    let words = split(heard);
    for (model, names) in models {
        for start in 0..words.len() {
            for cue in CUES {
                let Some(mut at) = phrase(&words, start, cue, true) else { continue };
                at = phrase(&words, at, "the", false).unwrap_or(at);
                let before = at;
                at = phrase(&words, at, "claude", false).unwrap_or(at);
                let Some(mut at) = names.iter().find_map(|name| phrase(&words, at, name, false).or_else(|| phrase(&words, before, name, false))) else { continue };
                // A version such as "5.6", then the word "model".
                let digit = |word: &Word| word.lower.len() == 1 && word.lower.as_bytes()[0].is_ascii_digit();
                if words.get(at).is_some_and(|word| digit(word) && blank(word.gap)) {
                    at += 1;
                    if words.get(at).is_some_and(|word| digit(word) && (word.gap == "." || word.gap == ",")) { at += 1 }
                }
                at = phrase(&words, at, "model", false).unwrap_or(at);
                let rest = format!("{} {}", &heard[..words[start].start], &heard[words[at - 1].end..]).to_lowercase().replace('’', "'");
                let alone = rest.split(|c: char| !(c.is_alphabetic() || c == '\'')).filter(|word| !word.is_empty()).all(|word| FILLER.contains(&word));
                return Some((model.clone(), alone));
            }
        }
    }
    None
}

// Big jobs

/// The folder to work in: somewhere inside the home folder, never hidden and never the home folder itself.
pub fn job_folder(path: &str, home: &str) -> Option<String> {
    let path = path.trim();
    let full = path.strip_prefix("~/").map_or(path.to_string(), |rest| format!("{home}/{rest}"));
    if full.contains(|c| is_newline(c) || c == '\0') { return None }
    let parts: Vec<&str> = full.strip_prefix(home)?.strip_prefix('/')?.split('/').filter(|part| !part.is_empty()).collect();
    // The Mac's disk ignores upper and lower case, so "library" is Library too.
    if parts.first()?.to_lowercase() == "library" || parts.iter().any(|part| part.starts_with('.')) { return None }
    Some(format!("{home}/{}", parts.join("/")))
}

/// `model` is one of the fixed names above, never text from Claude.
pub fn job_script(claude: &str, model: &str, folder: &str, task: &str) -> String {
    let quote = |value: &str| format!("'{}'", value.replace('\0', "").replace('\'', "'\\''"));
    let model = if model.is_empty() { String::new() } else { format!(" --model {model}") };
    format!("#!/bin/zsh\nrm -f -- \"$0\"\ncd {} || exit 1\nexec {}{model} -- {}\n", quote(folder), quote(claude), quote(task))
}
