//! Jarvis's core: its rules, its understanding of words, and its line to Claude. Only Rust's standard library.
//! The Swift side draws, listens, looks and clicks. The two meet in the few functions below.

mod action;
mod brain;
mod cloud;
mod json;
mod quick;
mod words;

use action::{Action, KeyCombo, Place, Verdict};
use brain::{Answer, Brain, Fail, Message, Setup};
use json::{object, text, Json};
use std::ffi::{c_char, c_void, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::time::Duration;

fn call(input: &Json) -> Option<Json> {
    let home = input.str("home").unwrap_or("");
    let optional = |value: Option<String>| value.map_or(Json::Null, Json::Str);
    Some(match input.str("call")? {
        "reply" => action::parse_reply(input.str("text")?, home),
        "judge" => {
            let action = Action::from_json(input.get("action")?)?;
            let (verdict, why) = match action::judge(&action, input.str("mode")?, input.str("target"), input.str("app"), input.flag("secure"), &Place { field: input.str("field"), name: input.str("name"), window: input.str("window") }, input.str("asked").unwrap_or("")) {
                Verdict::Go => ("go", ""),
                Verdict::Check(why) => ("check", why),
                Verdict::Ask(why) => ("ask", why),
                Verdict::Refuse(why) => ("refuse", why),
            };
            object([("verdict", text(verdict)), ("why", text(why))])
        }
        "summary" => object([("text", text(Action::from_json(input.get("action")?)?.summary(input.str("target"), home)))]),
        "key" => {
            let combo = KeyCombo::read(input.str("text")?)?;
            object([("code", Json::Num(combo.code.into())), ("modifiers", Json::Arr(combo.modifiers.into_iter().map(Json::Str).collect())), ("key", text(combo.key))])
        }
        "name" => {
            object([("text", optional(words::after_name(input.str("text")?, &list(input, "learned"), input.str("name").unwrap_or(""))))])
        }
        "opens" => object([("text", optional(words::opens_app(input.str("text")?, &list(input, "apps"))))]),
        "checkName" => match words::check_name(input.str("text")?) {
            Ok(name) => object([("text", text(name))]),
            Err(why) => object([("why", text(why))]),
        },
        "quick" => quick::quick(input.str("text")?, input.flag("browser"), input.flag("playing"))?,
        "learn" => object([("text", optional(words::can_learn(input.str("text")?)))]),
        "spoken" => object([("kind", text(words::short_reply(input.str("text")?)))]),
        "unfinished" => object([("unfinished", Json::Bool(words::unfinished(input.str("text")?, input.flag("reply"))))]),
        "writing" => object([("kind", text(words::writing_command(input.str("text")?)))]),
        "join" => object([("text", text(words::join(input.str("finished")?, input.str("text")?)))]),
        "request" => cloud::request(input)?,
        "answer" => cloud::answer(input.num("status")?, input.str("text")?),
        "models" => object([("models", cloud::models(input.str("text")?))]),
        "address" => object([("safe", Json::Bool(cloud::safe_address(input.str("text")?)))]),
        "model" => {
            let (model, alone) = words::model_choice(input.str("text")?, &pairs(input))?;
            object([("model", text(model)), ("alone", Json::Bool(alone))])
        }
        "folder" => object([("text", optional(words::job_folder(input.str("text")?, home)))]),
        "script" => object([("text", text(words::job_script(input.str("claude")?, input.str("model")?, input.str("folder")?, input.str("task")?)))]),
        "locate" => object([("text", optional(brain::locate(home)))]),
        "arguments" => object([("list", Json::Arr(brain::arguments(&setup(input)?).into_iter().map(Json::Str).collect()))]),
        "environment" => {
            let Json::Obj(all) = input.get("all")? else { return None };
            let all = all.iter().filter_map(|(name, value)| if let Json::Str(value) = value { Some((name.clone(), value.clone())) } else { None });
            object([("all", Json::Obj(brain::environment(all, home).into_iter().map(|(name, value)| (name, Json::Str(value))).collect()))])
        }
        "explain" => failure(brain::explain(input.str("text")?)),
        _ => return None,
    })
}

/// What the models are called, as [id, name, name, ...].
fn pairs(input: &Json) -> Vec<(String, Vec<String>)> {
    let Some(Json::Arr(items)) = input.get("models") else { return Vec::new() };
    items.iter().filter_map(|item| Some((item.str("id")?.to_string(), list(item, "names").into_iter().map(String::from).collect()))).collect()
}

fn list<'a>(input: &'a Json, name: &str) -> Vec<&'a str> {
    match input.get(name) {
        Some(Json::Arr(items)) => items.iter().filter_map(|item| if let Json::Str(value) = item { Some(value.as_str()) } else { None }).collect(),
        _ => Vec::new(),
    }
}

fn setup(input: &Json) -> Option<Setup> {
    Some(Setup { model: input.str("model")?.into(), effort: input.str("effort")?.into(), prompt: input.str("prompt")?.into() })
}

fn failure(why: Fail) -> Json {
    let (error, detail) = match why {
        Fail::NotInstalled => ("notInstalled", String::new()),
        Fail::NeedsLogin => ("needsLogin", String::new()),
        Fail::Stopped => ("stopped", String::new()),
        Fail::TimedOut => ("timedOut", String::new()),
        Fail::Failed(detail) => ("failed", detail),
    };
    object([("error", text(error)), ("why", text(detail))])
}

/// Safety: `data` must point to `length` readable bytes, or `length` must be 0.
unsafe fn read(data: *const u8, length: usize) -> Option<Json> {
    if data.is_null() || length == 0 { return None }
    Json::read(std::str::from_utf8(std::slice::from_raw_parts(data, length)).ok()?)
}

/// JSON escapes zero bytes, so the text always fits a C string.
fn c_text(json: &Json) -> CString {
    CString::new(json.write()).unwrap_or_default()
}

/// Takes and gives JSON. Null means the question made no sense; the Swift side then takes the safe way out.
/// Safety: as for `read`. The result must go back through `kestrel_free`.
#[no_mangle]
pub unsafe extern "C" fn kestrel_call(data: *const u8, length: usize) -> *mut c_char {
    let answer = catch_unwind(AssertUnwindSafe(|| read(data, length).as_ref().and_then(call)));
    answer.ok().flatten().map_or(std::ptr::null_mut(), |json| c_text(&json).into_raw())
}

/// Safety: `text` must come from `kestrel_call` and is gone afterwards.
#[no_mangle]
pub unsafe extern "C" fn kestrel_free(text: *mut c_char) {
    if !text.is_null() { drop(CString::from_raw(text)) }
}

/// Safety: as for `read`. The result must go back through `kestrel_brain_free`.
#[no_mangle]
pub unsafe extern "C" fn kestrel_brain_new(data: *const u8, length: usize, timeout: f64) -> *mut Brain {
    let input = read(data, length).unwrap_or(Json::Null);
    let timeout = Duration::try_from_secs_f64(timeout).unwrap_or(Duration::from_secs(120));
    Box::into_raw(Box::new(Brain::new(input.str("program").map(String::from), input.str("home").unwrap_or("").into(), timeout)))
}

/// Safety: `brain` must come from `kestrel_brain_new` and is gone afterwards.
#[no_mangle]
pub unsafe extern "C" fn kestrel_brain_free(brain: *mut Brain) {
    if !brain.is_null() { drop(Box::from_raw(brain)) }
}

/// The Swift side's own pointer, only carried along and handed back once.
struct Context(*mut c_void);
unsafe impl Send for Context {}

/// Calls `done` exactly once, on another thread, with {"text"} or {"error","why"}.
/// Safety: `brain` must be alive, and the data and picture pointers readable for their lengths.
#[no_mangle]
pub unsafe extern "C" fn kestrel_brain_ask(brain: *const Brain, data: *const u8, length: usize, jpeg: *const u8, jpeg_length: usize,
                                           context: *mut c_void, done: extern "C" fn(*mut c_void, *const c_char)) {
    let context = Context(context);
    let answer = Answer::new(move |result| {
        let context = context;
        let json = match result {
            Ok(answer) => object([("text", text(answer))]),
            Err(why) => failure(why),
        };
        done(context.0, c_text(&json).as_ptr());
    });
    let Some(input) = read(data, length) else { return };
    let (Some(setup), Some(question)) = (setup(&input), input.str("text")) else { return };
    let jpeg = (!jpeg.is_null() && jpeg_length > 0).then(|| std::slice::from_raw_parts(jpeg, jpeg_length).to_vec());
    (*brain).send(Message::Ask { text: question.into(), jpeg, setup, answer });
}

/// Safety: `brain` must be alive; data as for `read`.
#[no_mangle]
pub unsafe extern "C" fn kestrel_brain_warm(brain: *const Brain, data: *const u8, length: usize) {
    if let Some(setup) = read(data, length).as_ref().and_then(setup) { (*brain).send(Message::Warm(setup)) }
}

/// Safety: `brain` must be alive.
#[no_mangle]
pub unsafe extern "C" fn kestrel_brain_stop(brain: *const Brain, forget: bool) {
    (*brain).send(if forget { Message::Forget } else { Message::Stop });
}
