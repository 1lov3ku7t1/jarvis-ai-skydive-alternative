//! Writes requests for the AI services and reads their answers. Sending them is the Swift side's job.
//! Two formats cover nearly all of them: Anthropic's own, and the one OpenAI started that most others copied.

use crate::json::{object, text, Json};

/// One earlier message. Only words are kept: an old picture costs money and helps nobody.
struct Turn<'a> {
    person: bool,
    words: &'a str,
}

fn turns(input: &Json) -> Vec<Turn<'_>> {
    match input.get("turns") {
        Some(Json::Arr(items)) => items.iter().filter_map(|item| Some(Turn { person: item.flag("person"), words: item.str("text")? })).collect(),
        _ => Vec::new(),
    }
}

/// `plain` leaves out everything a model may not know. It is used after a service refused the fuller request.
pub fn request(input: &Json) -> Option<Json> {
    let (model, system, picture, plain) = (input.str("model")?, input.str("system")?, input.str("jpeg").filter(|data| !data.is_empty()), input.flag("plain"));
    let effort = input.str("effort").unwrap_or("low");
    let turns = turns(input);
    let last = turns.len().checked_sub(1)?;
    let anthropic = input.str("format")? == "anthropic";
    if input.str("format")? == "responses" { return Some(responses(input, &turns, model, system, picture, plain, effort)) }
    let mut messages = Vec::new();
    if !anthropic { messages.push(object([("role", text("system")), ("content", text(system))])) }
    for (index, turn) in turns.iter().enumerate() {
        let role = text(if turn.person { "user" } else { "assistant" });
        let content = match picture.filter(|_| index == last) {
            None => text(turn.words),
            Some(data) if anthropic => Json::Arr(vec![
                object([("type", text("image")), ("source", object([("type", text("base64")), ("media_type", text("image/jpeg")), ("data", text(data))]))]),
                object([("type", text("text")), ("text", text(turn.words))]),
            ]),
            Some(data) => {
                let mut image = vec![("url".to_string(), text(format!("data:image/jpeg;base64,{data}")))];
                if !plain && input.str("detail").is_some() { image.push(("detail".into(), text(input.str("detail")?))) }
                Json::Arr(vec![object([("type", text("text")), ("text", text(turn.words))]), object([("type", text("image_url")), ("image_url", Json::Obj(image))])])
            }
        };
        messages.push(object([("role", role), ("content", content)]));
    }
    let mut body = vec![("model".to_string(), text(model)), ("messages".into(), Json::Arr(messages))];
    if anthropic {
        body.push(("max_tokens".into(), Json::Num(16000.0)));
        body.push(("system".into(), text(system)));
        if !plain {
            body.push(("output_config".into(), object([("effort", text(effort))])));
            body.push(("cache_control".into(), object([("type", text("ephemeral"))])));
        }
    } else if !plain {
        body.push(("reasoning_effort".into(), text(effort)));
    }
    Some(Json::Obj(body))
}

/// OpenAI's newer format, the only one a ChatGPT plan takes. It wants the whole conversation every time and stores nothing.
fn responses(input: &Json, turns: &[Turn], model: &str, system: &str, picture: Option<&str>, plain: bool, effort: &str) -> Json {
    let messages = turns.iter().enumerate().map(|(index, turn)| {
        let mut parts = vec![object([("type", text(if turn.person { "input_text" } else { "output_text" })), ("text", text(turn.words))])];
        if let Some(data) = picture.filter(|_| index + 1 == turns.len()) {
            let mut image = vec![("type".to_string(), text("input_image")), ("image_url".into(), text(format!("data:image/jpeg;base64,{data}")))];
            if let Some(detail) = input.str("detail").filter(|_| !plain) { image.push(("detail".into(), text(detail))) }
            parts.push(Json::Obj(image));
        }
        object([("role", text(if turn.person { "user" } else { "assistant" })), ("content", Json::Arr(parts))])
    }).collect();
    let mut body = vec![("model".to_string(), text(model)), ("instructions".into(), text(system)), ("input".into(), Json::Arr(messages)), ("store".into(), Json::Bool(false)), ("stream".into(), Json::Bool(true))];
    if !plain { body.push(("reasoning".into(), object([("effort", text(effort))]))) }
    Json::Obj(body)
}

/// Puts the answer together from the events OpenAI streams. Only "response.completed" means it is whole.
fn streamed(body: &str) -> Json {
    let (mut words, mut done) = (String::new(), false);
    for line in body.lines() {
        let Some(event) = line.strip_prefix("data:").and_then(|data| Json::read(data.trim())) else { continue };
        match event.str("type") {
            Some("response.output_text.delta") => words.push_str(event.str("delta").unwrap_or("")),
            Some("response.refusal.delta") => return problem("declined", ""),
            Some("response.completed") => done = true,
            Some("response.failed" | "error") => {
                let error = event.get("response").and_then(|response| response.get("error")).or(event.get("error")).unwrap_or(&event);
                return plan_problem(error.str("code").unwrap_or("")).unwrap_or_else(|| problem("failed", error.str("message").unwrap_or("")));
            }
            _ => {}
        }
    }
    if !done { return problem("down", "") }
    if words.trim().is_empty() { problem("empty", "") } else { object([("text", text(words))]) }
}

/// What can go wrong with a ChatGPT plan, by OpenAI's own codes.
fn plan_problem(code: &str) -> Option<Json> {
    Some(match code {
        "subscription_sharing_usage_limit_exceeded" => problem("planUsed", ""),
        "subscription_sharing_user_not_eligible" => problem("planNotEligible", ""),
        "subscription_sharing_unsupported_capability" => problem("refused", ""),
        "subscription_sharing_invalid_user" | "chatpass_v2_scope_not_authorized" | "chatpass_v2_invalid_authorization_context" => problem("badKey", ""),
        "subscription_sharing_usage_unavailable" | "subscription_sharing_user_unavailable" => problem("down", ""),
        _ => return None,
    })
}

fn problem(kind: &str, why: &str) -> Json {
    object([("error", text(kind)), ("why", text(why.chars().take(200).collect::<String>()))])
}

/// What the service says went wrong. Never passed on for a refused key, because some services repeat part of the key.
fn complaint(body: &Json) -> String {
    let body = if let Json::Arr(items) = body { items.first().unwrap_or(body) } else { body };
    let error = body.get("error");
    error.and_then(|error| error.str("message")).or(body.str("error")).or(body.str("message")).or(body.str("detail")).unwrap_or("").trim().to_string()
}

/// {"text"} or {"error","why"}. `status` is the HTTP status.
pub fn answer(status: f64, body: &str) -> Json {
    if (200.0..300.0).contains(&status) && (body.starts_with("event:") || body.starts_with("data:")) { return streamed(body) }
    let json = Json::read(body).unwrap_or(Json::Null);
    if let Some(known) = json.get("error").and_then(|error| error.str("code")).and_then(plan_problem) { return known }
    let why = complaint(&json);
    let lower = format!("{why} {}", json.get("error").map(Json::write).unwrap_or_default()).to_lowercase();
    let broke = ["insufficient_quota", "insufficient balance", "credit balance", "billing", "payment required", "exceeded your current quota"].iter().any(|sign| lower.contains(sign));
    match status as u32 {
        200..=299 => {}
        401 | 403 => return problem("badKey", ""),
        402 => return problem("noCredit", ""),
        _ if broke => return problem("noCredit", ""),
        404 => return problem("noModel", &why),
        429 => return problem("busy", ""),
        400 | 413 | 415 | 422 => return problem("refused", &why),
        500.. => return problem("down", ""),
        _ => return problem("failed", &why),
    }
    // Anthropic
    if let Some(Json::Arr(blocks)) = json.get("content") {
        if json.str("stop_reason") == Some("refusal") { return problem("declined", "") }
        let words: String = blocks.iter().filter(|block| block.str("type") == Some("text")).filter_map(|block| block.str("text")).collect();
        return if words.trim().is_empty() { problem("empty", "") } else { object([("text", text(words))]) };
    }
    // Everyone else
    let message = match json.get("choices") {
        Some(Json::Arr(choices)) => choices.first().and_then(|choice| choice.get("message")),
        _ => None,
    };
    let Some(message) = message else { return problem("failed", if why.is_empty() { "The answer couldn't be read." } else { &why }) };
    if message.str("refusal").is_some_and(|refusal| !refusal.is_empty()) { return problem("declined", "") }
    let words = match message.get("content") {
        Some(Json::Str(words)) => words.clone(),
        Some(Json::Arr(parts)) => parts.iter().filter_map(|part| part.str("text")).collect(),
        _ => String::new(),
    };
    if words.trim().is_empty() { problem("empty", "") } else { object([("text", text(words))]) }
}

/// Whether a model can see pictures. None when the service doesn't say.
fn sees(model: &Json) -> Option<bool> {
    let lists = [model.get("input_modalities"), model.get("architecture").and_then(|part| part.get("input_modalities"))];
    if let Some(Json::Arr(kinds)) = lists.into_iter().flatten().next() { return Some(kinds.contains(&text("image"))) }
    let abilities = model.get("capabilities")?;
    match (abilities.get("image_input"), abilities.get("vision")) {
        (Some(image), _) => Some(image.flag("supported")),
        (_, Some(Json::Bool(vision))) => Some(*vision),
        _ => None,
    }
}

/// The models worth offering, newest first where the service says when they were made.
pub fn models(body: &str) -> Json {
    let json = Json::read(body).unwrap_or(Json::Null);
    let list = match (json.get("data"), json.get("models"), &json) {
        (Some(Json::Arr(items)), _, _) | (_, Some(Json::Arr(items)), _) | (_, _, Json::Arr(items)) => items.clone(),
        _ => Vec::new(),
    };
    // These make sound, pictures or numbers, or only work in other ways than a chat.
    const OTHER: [&str; 27] = [
        "embed", "tts", "whisper", "transcri", "audio", "realtime", "dall-e", "image", "imagen", "veo", "sora", "video", "moderation", "instruct", "search", "rerank", "ocr",
        "babbage", "davinci", "codex", "lyria", "aqa", "robotics", "live", "guard", "voxtral", "music",
    ];
    let mut found: Vec<(f64, String, String)> = Vec::new();
    for item in &list {
        let Some(id) = item.str("id").or(item.str("slug")).or(item.str("name")) else { continue };
        let id = id.strip_prefix("models/").unwrap_or(id);
        let lower = id.to_lowercase();
        if item.str("visibility").is_some_and(|shown| shown != "list") { continue }
        if OTHER.iter().any(|word| lower.contains(word)) || sees(item) == Some(false) || found.iter().any(|(_, known, _)| known == id) { continue }
        let name = item.str("display_name").or(item.str("name").filter(|name| !name.contains('/'))).unwrap_or(id);
        // Anthropic gives a date as text. Text dates sort like numbers once only the digits are left.
        let made = item.num("created").unwrap_or_else(|| {
            let digits: String = item.str("created_at").unwrap_or("").chars().filter(char::is_ascii_digit).take(14).collect();
            digits.parse().unwrap_or(0.0)
        });
        found.push((made, id.to_string(), name.to_string()));
    }
    found.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));
    Json::Arr(found.into_iter().take(400).map(|(_, id, name)| object([("id", text(id)), ("name", text(name))])).collect())
}

/// Whether an address may get a key: encrypted, or on this very Mac.
pub fn safe_address(address: &str) -> bool {
    let lower = address.trim().to_lowercase();
    if let Some(rest) = lower.strip_prefix("https://") { return !rest.is_empty() && !rest.starts_with('/') && !rest.contains(['@', ' ', '?', '#']) }
    let Some(rest) = lower.strip_prefix("http://") else { return false };
    let host = rest.split(['/', ':']).next().unwrap_or("");
    !rest.contains(['@', ' ', '?', '#']) && ["localhost", "127.0.0.1"].contains(&host)
}
