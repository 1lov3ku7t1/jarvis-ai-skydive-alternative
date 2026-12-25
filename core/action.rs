//! What Claude may ask for, and the rules that decide when a person must say yes. Claude can't change any of this.

use crate::json::{object, text, Json};
use crate::words::{self, is_newline};

#[derive(Clone, Debug, PartialEq)]
pub enum Action {
    /// `on` is what Claude calls the target. It only matters where macOS has no name for it.
    Click { x: f64, y: f64, right: bool, count: f64, on: Option<String> },
    Type(String),
    Key(String),
    Scroll { x: f64, y: f64, down: f64 },
    Open(String),
    Wait(f64),
    Code { folder: String, task: String },
    /// Writes down what the person says from now on.
    Dictate,
}

// Reading Claude's reply

fn not_json() -> Json {
    object([("error", text("notJSON"))])
}

/// Reads Claude's JSON reply. Anything unexpected is an error, never a guess.
pub fn parse_reply(reply: &str, home: &str) -> Json {
    let (Some(start), Some(end)) = (reply.find('{'), reply.rfind('}')) else { return not_json() };
    if start >= end { return not_json() }
    let Some(json) = Json::read(&reply[start..=end]) else { return not_json() };
    let say = text(json.str("say").unwrap_or(""));
    match json.get("action") {
        None | Some(Json::Null) => object([("say", say), ("ask", Json::Bool(json.flag("ask"))), ("action", Json::Null)]),
        Some(raw) => match read_action(raw, home) {
            Ok(action) => match read_rest(json.get("then"), home) {
                Ok(then) => object([("say", say), ("ask", Json::Bool(false)), ("action", action.to_json()), ("then", Json::Arr(then)), ("done", Json::Bool(json.flag("done")))]),
                Err(why) => object([("error", text("badAction")), ("why", text(why))]),
            },
            Err(why) => object([("error", text("badAction")), ("why", text(why))]),
        },
    }
}

/// Steps that follow without another look. Only keys and text: a place on the screen may have moved by then.
fn read_rest(raw: Option<&Json>, home: &str) -> Result<Vec<Json>, String> {
    let items = match raw {
        None | Some(Json::Null) => return Ok(Vec::new()),
        Some(Json::Arr(items)) => items,
        Some(_) => return Err("then needs a list of actions".into()),
    };
    if items.len() > 4 { return Err("then takes at most 4 actions".into()) }
    items.iter().map(|item| match read_action(item, home)? {
        action @ (Action::Type(_) | Action::Key(_) | Action::Wait(_)) => Ok(action.to_json()),
        _ => Err("then takes only key, type and wait".into()),
    }).collect()
}

fn read_action(raw: &Json, home: &str) -> Result<Action, String> {
    let kind = raw.str("type").ok_or("action needs a type")?;
    let number = |name: &str| raw.num(name).ok_or(format!("{kind} needs a number for {name}"));
    let string = |name: &str| raw.str(name).filter(|value| !value.is_empty()).map(String::from).ok_or(format!("{kind} needs text for {name}"));
    let click = |right, count| Ok(Action::Click { x: number("x")?, y: number("y")?, right, count, on: raw.str("on").filter(|name| !name.trim().is_empty()).map(String::from) });
    match kind {
        "click" => click(false, 1.0),
        "double_click" => click(false, 2.0),
        "right_click" => click(true, 1.0),
        "type" => Ok(Action::Type(string("text")?)),
        "key" => {
            let keys = string("keys")?;
            if KeyCombo::read(&keys).is_none() { return Err(format!("unknown key: {keys}")) }
            Ok(Action::Key(keys))
        }
        "scroll" => Ok(Action::Scroll { x: number("x")?, y: number("y")?, down: number("down")? }),
        "open" => Ok(Action::Open(string("app")?)),
        "wait" => Ok(Action::Wait(number("seconds")?.clamp(0.0, 10.0))),
        "code" => {
            let folder = words::job_folder(&string("folder")?, home).ok_or("code needs a folder inside the home folder")?;
            Ok(Action::Code { folder, task: string("task")? })
        }
        "dictate" => Ok(Action::Dictate),
        _ => Err(format!("unknown action: {kind}")),
    }
}

// To and from the Swift side

impl Action {
    pub fn to_json(&self) -> Json {
        let num = Json::Num;
        match self {
            Action::Click { x, y, right, count, on } => object([("type", text("click")), ("x", num(*x)), ("y", num(*y)), ("right", Json::Bool(*right)), ("count", num(*count)), ("on", on.as_ref().map_or(Json::Null, text))]),
            Action::Type(value) => object([("type", text("type")), ("text", text(value))]),
            Action::Key(keys) => object([("type", text("key")), ("keys", text(keys))]),
            Action::Scroll { x, y, down } => object([("type", text("scroll")), ("x", num(*x)), ("y", num(*y)), ("down", num(*down))]),
            Action::Open(app) => object([("type", text("open")), ("app", text(app))]),
            Action::Wait(seconds) => object([("type", text("wait")), ("seconds", num(*seconds))]),
            Action::Dictate => object([("type", text("dictate"))]),
            Action::Code { folder, task } => object([("type", text("code")), ("folder", text(folder)), ("task", text(task))]),
        }
    }

    pub fn from_json(json: &Json) -> Option<Action> {
        let string = |name| json.str(name).map(String::from);
        Some(match json.str("type")? {
            "click" => Action::Click { x: json.num("x")?, y: json.num("y")?, right: json.flag("right"), count: json.num("count")?, on: string("on") },
            "type" => Action::Type(string("text")?),
            "key" => Action::Key(string("keys")?),
            "scroll" => Action::Scroll { x: json.num("x")?, y: json.num("y")?, down: json.num("down")? },
            "open" => Action::Open(string("app")?),
            "wait" => Action::Wait(json.num("seconds")?),
            "dictate" => Action::Dictate,
            "code" => Action::Code { folder: string("folder")?, task: string("task")? },
            _ => return None,
        })
    }

    pub fn summary(&self, target: Option<&str>, home: &str) -> String {
        let own = if let Action::Click { on, .. } = self { on.as_deref() } else { None };
        let place = target.filter(|name| !name.is_empty()).or(own).map_or("an unnamed spot".into(), |name| format!("“{name}”"));
        match self {
            Action::Click { right: true, .. } => format!("Right-click {place}"),
            Action::Click { count, .. } if *count == 2.0 => format!("Double-click {place}"),
            Action::Click { .. } => format!("Click {place}"),
            Action::Type(value) => format!("Type: {value}"),
            Action::Key(keys) => format!("Press {keys}"),
            Action::Scroll { down, .. } => (if *down >= 0.0 { "Scroll down" } else { "Scroll up" }).into(),
            Action::Open(app) => format!("Open {app}"),
            Action::Code { folder, task } => {
                let short = folder.strip_prefix(home).filter(|rest| rest.is_empty() || rest.starts_with('/')).map(|rest| format!("~{rest}"));
                format!("Start in {}: {task}", short.as_ref().unwrap_or(folder))
            }
            Action::Wait(seconds) => format!("Wait {} s", seconds.round()),
            Action::Dictate => "Write down what you say".into(),
        }
    }
}

// Keys

/// A shortcut such as "cmd+shift+t", using US key positions.
#[derive(Debug, PartialEq)]
pub struct KeyCombo {
    pub code: u16,
    pub modifiers: Vec<String>,
    pub key: String,
}

const CODES: [(&str, u16); 60] = [
    ("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7), ("c", 8), ("v", 9), ("b", 11), ("q", 12),
    ("w", 13), ("e", 14), ("r", 15), ("y", 16), ("t", 17), ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("6", 22), ("5", 23),
    ("=", 24), ("9", 25), ("7", 26), ("-", 27), ("8", 28), ("0", 29), ("]", 30), ("o", 31), ("u", 32), ("[", 33), ("i", 34),
    ("p", 35), ("return", 36), ("l", 37), ("j", 38), ("'", 39), ("k", 40), (";", 41), ("\\", 42), (",", 43), ("/", 44),
    ("n", 45), ("m", 46), (".", 47), ("tab", 48), ("space", 49), ("`", 50), ("delete", 51), ("escape", 53),
    ("home", 115), ("pageup", 116), ("end", 119), ("pagedown", 121), ("left", 123), ("right", 124), ("down", 125), ("up", 126),
];

impl KeyCombo {
    pub fn read(keys: &str) -> Option<KeyCombo> {
        let lower = keys.to_lowercase();
        let mut parts: Vec<&str> = lower.split('+').filter(|part| !part.is_empty()).map(|part| match part.trim() {
            "enter" => "return",
            "esc" => "escape",
            "backspace" => "delete",
            "command" => "cmd",
            "option" | "opt" => "alt",
            "control" => "ctrl",
            other => other,
        }).collect();
        let key = parts.pop()?;
        let code = CODES.iter().find(|(name, _)| *name == key)?.1;
        if !parts.iter().all(|part| ["cmd", "shift", "alt", "ctrl"].contains(part)) { return None }
        parts.sort();
        parts.dedup();
        Some(KeyCombo { code, modifiers: parts.into_iter().map(String::from).collect(), key: key.into() })
    }
}

// Safety

#[derive(Debug, PartialEq)]
pub enum Verdict {
    Go,
    /// Claude must think again whether the person's request needs this. The person isn't asked.
    Check(&'static str),
    Ask(&'static str),
    Refuse(&'static str),
}

/// Buttons that are hard to undo, by what they do, and the beginnings of words with which a person asks for that.
struct Risk {
    labels: &'static [&'static str],
    asked: &'static [&'static str],
    never: &'static [&'static str],
    why: &'static str,
}
const PAY: Risk = Risk {
    labels: &["pay", "buy", "purchase", "order", "checkout", "transfer", "donate", "купить", "оплатить", "заказать", "сатып алу", "төлеу"],
    asked: &[],
    never: &["don't buy", "don't pay", "don't order", "do not buy", "do not pay", "не покупай", "не плати"],
    why: "This may pay for something.",
};
const SEND: Risk = Risk {
    labels: &["send", "submit", "post", "publish", "share", "tweet", "sending", "отправить", "опубликовать", "поделиться", "жіберу", "жариялау", "бөлісу"],
    asked: &["send", "sent", "text", "messag", "reply", "respond", "answer", "tell", "email", "mail", "ask", "post", "publish", "share", "tweet", "comment", "submit", "hand",
             "отправ", "напиши", "ответ", "скажи", "спроси", "опублик", "сдай", "жібер", "жаз"],
    never: &["don't send", "do not send", "without sending", "don't post", "don't submit", "do not submit", "не отправляй"],
    why: "This may send something to people.",
};
const DELETE: Risk = Risk {
    labels: &["delete", "remove", "erase", "trash", "empty", "discard", "deleting", "uninstall", "удалить", "стереть", "очистить", "жою"],
    asked: &["delet", "remov", "eras", "clear", "clean", "empt", "trash", "discard", "uninstall", "rid", "удал", "очист", "стер", "стир", "убер", "жой", "өшір"],
    never: &["don't delete", "do not delete", "don't remove", "without deleting", "не удаляй"],
    why: "This may delete something.",
};
const CHANGE: Risk = Risk {
    labels: &["confirm", "allow", "authorize", "accept", "agree", "install", "sign in", "log in", "sign out", "log out", "login", "logout", "unsubscribe", "reset", "shut down",
              "restart", "подтвердить", "разрешить", "войти", "выйти", "установить", "принять", "отписаться", "растау", "кіру", "шығу", "орнату"],
    asked: &["confirm", "allow", "authori", "accept", "agree", "install", "sign", "log", "unsubscri", "reset", "shut", "restart", "reboot", "turn", "подтверд", "разреш", "войд", "зайд",
             "выйд", "установ", "прим", "отпиш", "перезагруз", "выключ", "орнат"],
    never: &["don't install", "don't allow", "don't sign", "don't log", "не разрешай", "не устанавливай"],
    why: "This may change an account, a permission or this Mac.",
};
const SYSTEM: Risk = Risk {
    labels: &[],
    asked: &["terminal", "command", "setting", "preference", "password", "keychain", "script", "wifi", "wi", "bluetooth", "display", "dark", "sound", "терминал", "настройк", "парол"],
    never: &[],
    why: "This app can change your Mac.",
};
const RISKS: [&Risk; 4] = [&PAY, &SEND, &DELETE, &CHANGE];

impl Risk {
    /// `asked` is what the person said lately. Their words are the permission.
    fn verdict(&self, mode: &str, asked: &str) -> Verdict {
        if mode != "all" { return Verdict::Ask(self.why) }
        let asked = asked.to_lowercase().replace('’', "'");
        if self.never.iter().any(|words| asked.contains(words)) { return Verdict::Refuse("The person said not to do that.") }
        if self.why == PAY.why { return Verdict::Ask(self.why) }
        let wanted = asked.split(|c: char| !c.is_alphanumeric()).any(|word| self.asked.iter().any(|start| word.starts_with(start)));
        if wanted { Verdict::Go } else { Verdict::Check(self.why) }
    }
}
const SENSITIVE_APPS: [&str; 11] = [
    "com.apple.terminal", "com.googlecode.iterm2", "com.apple.systempreferences", "com.apple.passwords",
    "com.apple.keychainaccess", "com.apple.scripteditor2", "com.1password.1password", "com.bitwarden.desktop",
    "dev.warp.warp-stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty",
];

const MESSENGERS: [&str; 13] = [
    "com.apple.mobilesms", "net.whatsapp.whatsapp", "ru.keepcoder.telegram", "com.tdesktop.telegram", "org.telegram.desktop", "com.tinyspeck.slackmacgap",
    "com.hnc.discord", "com.microsoft.teams2", "com.microsoft.teams", "us.zoom.xos", "com.facebook.archon", "com.viber.osx", "org.whispersystems.signal-desktop",
];
const MESSENGER_SITES: [&str; 10] = ["whatsapp", "telegram", "messenger", "slack", "discord", "instagram", "microsoft teams", "linkedin", "facebook", "вконтакте"];
const BROWSERS: [&str; 9] = [
    "com.apple.safari", "com.google.chrome", "org.mozilla.firefox", "com.microsoft.edgemac", "company.thebrowser.browser", "com.brave.browser",
    "com.operasoftware.opera", "ru.yandex.desktop.yandex-browser", "com.vivaldi.vivaldi",
];
/// Here the whole window is the document, and macOS may not name the place where the text goes.
const WRITING_APPS: [&str; 5] = ["com.microsoft.word", "com.apple.iwork.pages", "com.microsoft.powerpoint", "com.apple.iwork.keynote", "com.microsoft.excel"];

/// Signs of paying, in the name of the field or the window.
const PAYING: [&str; 25] = [
    "checkout", "payment", "pay", "card", "cvv", "cvc", "billing", "iban", "donate", "donation", "purchase", "transfer", "оплата", "оплатить", "платёж", "платеж",
    "корзина", "карта", "карты", "төлем", "pago", "paiement", "zahlung", "kasse", "bank",
];
/// Signs of writing to people, in the name of the field.
const WRITING_TO_PEOPLE: [&str; 17] = [
    "message", "comment", "reply", "chat", "tweet", "post", "сообщение", "сообщения", "комментарий", "ответ", "ответить", "чат", "хабарлама", "пікір", "mensaje", "nachricht", "say",
];
const ASSISTANTS: [&str; 6] = ["chatgpt", "claude", "gemini", "perplexity", "copilot", "deepseek"];

/// Where the typed text will go.
#[derive(Default)]
pub struct Place<'a> {
    /// "line" or "area" for a text field; None when macOS names none.
    pub field: Option<&'a str>,
    /// Everything macOS says about the field, such as "Search" or "Поиск".
    pub name: Option<&'a str>,
    pub window: Option<&'a str>,
}

/// Whether one of the words stands in the text as a whole word. "Flashcards" is no card.
fn says(text: &str, words: &[&str]) -> bool {
    text.to_lowercase().split(|c: char| !c.is_alphanumeric()).any(|part| words.contains(&part))
}

/// Return opens a page, starts a search or a new line. It asks only where there are signs that it would pay
/// something or send words to people. What isn't recognised is no reason to ask.
fn return_risk(app: Option<&str>, place: &Place) -> Option<&'static Risk> {
    let Some(app) = app.map(str::to_lowercase) else { return Some(&SEND) };
    if MESSENGERS.contains(&app.as_str()) { return Some(&SEND) }
    if !BROWSERS.contains(&app.as_str()) { return None }
    let (name, window) = (place.name.unwrap_or(""), place.window.unwrap_or(""));
    let search = ["search", "address", "url", "поиск", "найти", "искать", "іздеу", "buscar", "recherch", "such", "ara", "cerca", "搜索", "検索"];
    if search.iter().any(|word| if word.len() > 3 { name.to_lowercase().contains(word) } else { says(name, &[word]) }) { return None }
    if says(name, &PAYING) || says(window, &PAYING) { return Some(&PAY) }
    let title = window.to_lowercase();
    if ASSISTANTS.iter().any(|site| title.contains(site)) { return None }
    if MESSENGER_SITES.iter().any(|site| title.contains(site)) || says(name, &WRITING_TO_PEOPLE) { return Some(&SEND) }
    None
}

/// The label of a button that is hard to undo. Long texts are titles and sentences, not buttons:
/// a video called "Why I buy old houses and what I learned" is safe to open.
fn risky_label(name: &str) -> Option<&'static Risk> {
    let name = name.to_lowercase();
    name.split([',', '|', '\n']).find_map(|label| {
        let words: Vec<&str> = label.split(|c: char| !c.is_alphanumeric()).filter(|word| !word.is_empty()).collect();
        RISKS.into_iter().find(|risk| risk.labels.iter().any(|risky| {
            let risky: Vec<&str> = risky.split(' ').collect();
            words.len() <= 4 && words.windows(risky.len()).any(|part| part == risky) || words.len() <= 7 && words.starts_with(&risky)
        }))
    })
}

/// `target` is the name macOS gives the thing under the pointer; None when it gives none.
pub fn judge(action: &Action, mode: &str, target: Option<&str>, app: Option<&str>, secure_field: bool, place: &Place, asked: &str) -> Verdict {
    use Verdict::*;
    if !["ask", "auto", "all"].contains(&mode) { return Refuse("Jarvis is set to look and talk only.") }
    if secure_field && matches!(action, Action::Type(_) | Action::Key(_) | Action::Dictate) { return Refuse("A password field is active. Type passwords yourself.") }
    if matches!(action, Action::Wait(_)) { return Go }
    // Claude Code asks for itself, in Terminal, before it changes anything.
    if matches!(action, Action::Code { .. }) { return if mode == "all" { Go } else { Ask("Claude Code will do this in Terminal.") } }
    if mode == "ask" { return Ask("") }
    if app.is_some_and(|id| SENSITIVE_APPS.contains(&id.to_lowercase().as_str())) {
        let verdict = SYSTEM.verdict(mode, asked);
        if verdict != Go { return verdict }
    }
    let risk = |found: Option<&Risk>| found.map_or(Go, |risk| risk.verdict(mode, asked));
    match action {
        Action::Click { right: true, .. } => Go,
        Action::Click { on, .. } => match target.filter(|name| !name.is_empty()).or(on.as_deref()) {
            None if mode == "all" => Check("Neither macOS nor you named what is there. Say in \"on\" what it is."),
            None => Ask("I can't tell what is under the pointer."),
            Some(name) => risk(risky_label(name)),
        },
        Action::Type(value) if value.contains(is_newline) => risk(return_risk(app, place)),
        Action::Type(_) | Action::Dictate => Go,
        Action::Key(keys) => match KeyCombo::read(keys) {
            None => Refuse("Unknown key."),
            Some(combo) => {
                let has = |name: &str| combo.modifiers.iter().any(|modifier| modifier == name);
                let command = has("cmd") || has("ctrl");
                let writing = place.field.is_some() || app.is_some_and(|id| WRITING_APPS.contains(&id.to_lowercase().as_str()));
                match combo.key.as_str() {
                    "return" if command => risk(Some(&SEND)),
                    "return" => risk(return_risk(app, place)),
                    "delete" if !writing => risk(Some(&DELETE)),
                    "c" | "f" | "l" | "t" | "a" | "v" | "z" | "s" | "n" => Go,
                    // With Shift, some of these send a mail or close things.
                    "x" | "b" | "i" | "u" | "o" | "=" | "-" | "left" | "right" | "up" | "down" | "home" | "end" | "delete" if command && !has("shift") => Go,
                    "left" | "right" | "up" | "down" | "home" | "end" => Go,
                    _ if !command => Go,
                    "d" if mode == "all" && has("shift") && app.is_some_and(|id| id.eq_ignore_ascii_case("com.apple.mail")) => risk(Some(&SEND)),
                    "q" if mode == "all" && has("shift") => risk(Some(&CHANGE)), // Logs out of the Mac.
                    _ if mode == "all" => Go,
                    _ => Ask("This shortcut may change something."),
                }
            }
        },
        Action::Open(_) | Action::Scroll { .. } | Action::Wait(_) => Go,
        Action::Code { .. } => Ask(""),
    }
}
