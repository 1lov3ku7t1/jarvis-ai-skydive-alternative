//! A small, strict JSON reader and writer, so the core needs no packages.

#[derive(Clone, Debug, PartialEq)]
pub enum Json {
    Null,
    Bool(bool),
    Num(f64),
    Str(String),
    Arr(Vec<Json>),
    Obj(Vec<(String, Json)>),
}

pub fn text(value: impl Into<String>) -> Json {
    Json::Str(value.into())
}

pub fn object<const N: usize>(fields: [(&str, Json); N]) -> Json {
    Json::Obj(fields.into_iter().map(|(name, value)| (name.to_string(), value)).collect())
}

impl Json {
    pub fn get(&self, name: &str) -> Option<&Json> {
        match self {
            Json::Obj(fields) => fields.iter().find(|(key, _)| key == name).map(|(_, value)| value),
            _ => None,
        }
    }
    pub fn str(&self, name: &str) -> Option<&str> {
        match self.get(name) {
            Some(Json::Str(value)) => Some(value),
            _ => None,
        }
    }
    pub fn num(&self, name: &str) -> Option<f64> {
        match self.get(name) {
            Some(Json::Num(value)) if value.is_finite() => Some(*value),
            _ => None,
        }
    }
    pub fn flag(&self, name: &str) -> bool {
        matches!(self.get(name), Some(Json::Bool(true)))
    }

    /// Anything that isn't exactly one JSON value gives None. So does a repeated key, which could hide something.
    pub fn read(source: &str) -> Option<Json> {
        let mut reader = Reader { source, at: 0 };
        let value = reader.value(0)?;
        reader.space();
        (reader.at == source.len()).then_some(value)
    }

    pub fn write(&self) -> String {
        let mut out = String::new();
        self.write_to(&mut out);
        out
    }

    fn write_to(&self, out: &mut String) {
        match self {
            Json::Null => out.push_str("null"),
            Json::Bool(value) => out.push_str(if *value { "true" } else { "false" }),
            Json::Num(value) if value.is_finite() => out.push_str(&value.to_string()),
            Json::Num(_) => out.push_str("null"),
            Json::Str(value) => write_text(value, out),
            Json::Arr(items) => {
                out.push('[');
                for (index, item) in items.iter().enumerate() {
                    if index > 0 { out.push(',') }
                    item.write_to(out);
                }
                out.push(']');
            }
            Json::Obj(fields) => {
                out.push('{');
                for (index, (name, value)) in fields.iter().enumerate() {
                    if index > 0 { out.push(',') }
                    write_text(name, out);
                    out.push(':');
                    value.write_to(out);
                }
                out.push('}');
            }
        }
    }
}

fn write_text(value: &str, out: &mut String) {
    out.push('"');
    for c in value.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
}

struct Reader<'a> {
    source: &'a str,
    at: usize,
}

impl Reader<'_> {
    fn peek(&self) -> Option<u8> {
        self.source.as_bytes().get(self.at).copied()
    }
    fn space(&mut self) {
        while matches!(self.peek(), Some(b' ' | b'\n' | b'\r' | b'\t')) { self.at += 1 }
    }
    fn take(&mut self, wanted: &str) -> Option<()> {
        self.source[self.at..].starts_with(wanted).then(|| self.at += wanted.len())
    }

    fn value(&mut self, depth: usize) -> Option<Json> {
        if depth > 100 { return None }
        self.space();
        match self.peek()? {
            b'n' => self.take("null").map(|_| Json::Null),
            b't' => self.take("true").map(|_| Json::Bool(true)),
            b'f' => self.take("false").map(|_| Json::Bool(false)),
            b'"' => self.string().map(Json::Str),
            b'[' => {
                self.at += 1;
                let mut items = Vec::new();
                self.space();
                if self.take("]").is_some() { return Some(Json::Arr(items)) }
                loop {
                    items.push(self.value(depth + 1)?);
                    self.space();
                    if self.take("]").is_some() { return Some(Json::Arr(items)) }
                    self.take(",")?;
                }
            }
            b'{' => {
                self.at += 1;
                let mut fields: Vec<(String, Json)> = Vec::new();
                self.space();
                if self.take("}").is_some() { return Some(Json::Obj(fields)) }
                loop {
                    self.space();
                    let name = self.string()?;
                    if fields.iter().any(|(key, _)| *key == name) { return None }
                    self.space();
                    self.take(":")?;
                    fields.push((name, self.value(depth + 1)?));
                    self.space();
                    if self.take("}").is_some() { return Some(Json::Obj(fields)) }
                    self.take(",")?;
                }
            }
            _ => self.number(),
        }
    }

    fn digits(&mut self) -> Option<()> {
        let start = self.at;
        while matches!(self.peek(), Some(b'0'..=b'9')) { self.at += 1 }
        (self.at > start).then_some(())
    }

    fn number(&mut self) -> Option<Json> {
        let start = self.at;
        if self.peek() == Some(b'-') { self.at += 1 }
        if self.peek() == Some(b'0') { self.at += 1 } else { self.digits()? }
        if self.peek() == Some(b'.') { self.at += 1; self.digits()? }
        if matches!(self.peek(), Some(b'e' | b'E')) {
            self.at += 1;
            if matches!(self.peek(), Some(b'+' | b'-')) { self.at += 1 }
            self.digits()?
        }
        self.source[start..self.at].parse().ok().map(Json::Num)
    }

    fn unit(&mut self) -> Option<u32> {
        let digits = self.source.get(self.at..self.at + 4)?;
        if !digits.bytes().all(|b| b.is_ascii_hexdigit()) { return None }
        self.at += 4;
        u32::from_str_radix(digits, 16).ok()
    }

    fn string(&mut self) -> Option<String> {
        self.take("\"")?;
        let mut out = String::new();
        loop {
            let c = self.source[self.at..].chars().next()?;
            self.at += c.len_utf8();
            match c {
                '"' => return Some(out),
                '\\' => {
                    let escape = self.peek()?;
                    self.at += 1;
                    out.push(match escape {
                        b'"' => '"',
                        b'\\' => '\\',
                        b'/' => '/',
                        b'b' => '\u{8}',
                        b'f' => '\u{c}',
                        b'n' => '\n',
                        b'r' => '\r',
                        b't' => '\t',
                        b'u' => {
                            let mut code = self.unit()?;
                            // Characters beyond the first 65,536 arrive as two halves.
                            if (0xD800..0xDC00).contains(&code) {
                                self.take("\\u")?;
                                let low = self.unit()?;
                                if !(0xDC00..0xE000).contains(&low) { return None }
                                code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
                            }
                            char::from_u32(code)?
                        }
                        _ => return None,
                    });
                }
                c if (c as u32) < 0x20 => return None,
                c => out.push(c),
            }
        }
    }
}
