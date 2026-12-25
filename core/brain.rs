//! Talks to Claude through the Claude Code program already on this Mac, so it uses that login's plan.
//! Claude gets no tools here: it can only answer with text, and Jarvis decides what to do with it.

use crate::json::{object, text, Json};
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::{channel, Receiver, RecvTimeoutError, Sender};
use std::thread;
use std::time::{Duration, Instant};

#[derive(Clone, Debug, PartialEq)]
pub enum Fail {
    NotInstalled,
    NeedsLogin,
    Stopped,
    TimedOut,
    Failed(String),
}

#[derive(Clone, PartialEq)]
pub struct Setup {
    pub model: String,
    pub effort: String,
    pub prompt: String,
}

/// Delivers exactly one answer. If it is ever dropped unused, it reports a failure, so nobody waits forever.
pub struct Answer(Option<Box<dyn FnOnce(Result<String, Fail>) + Send>>);

impl Answer {
    pub fn new(deliver: impl FnOnce(Result<String, Fail>) + Send + 'static) -> Self {
        Answer(Some(Box::new(deliver)))
    }
    fn send(mut self, result: Result<String, Fail>) {
        if let Some(deliver) = self.0.take() { deliver(result) }
    }
}
impl Drop for Answer {
    fn drop(&mut self) {
        if let Some(deliver) = self.0.take() { deliver(Err(Fail::Failed("Jarvis's core stopped. Reopen Jarvis.".into()))) }
    }
}

pub enum Message {
    Ask { text: String, jpeg: Option<Vec<u8>>, setup: Setup, answer: Answer },
    /// Starts Claude Code early, while the person is still talking, so the answer comes sooner.
    Warm(Setup),
    /// Ends the current answer. What was said so far is kept for the next question.
    Stop,
    Forget,
    Quit,
    Line(u64, Vec<u8>),
    Errors(u64, Vec<u8>),
}

pub struct Brain(Sender<Message>);

impl Brain {
    pub fn new(program: Option<String>, home: String, timeout: Duration) -> Self {
        let (sender, inbox) = channel();
        let mut worker = Worker {
            program, home, timeout, sender: sender.clone(), live: None, greeted: false, generation: 0,
            errors: Vec::new(), waiting: None, exited: None, history: Vec::new(), dropping: None, open: None, pictures: 0,
        };
        thread::spawn(move || worker.run(inbox));
        Brain(sender)
    }
    pub fn send(&self, message: Message) {
        let _ = self.0.send(message);
    }
}
impl Drop for Brain {
    fn drop(&mut self) {
        self.send(Message::Quit);
    }
}

pub fn locate(home: &str) -> Option<String> {
    let places = [format!("{home}/.local/bin/claude"), "/opt/homebrew/bin/claude".into(), "/usr/local/bin/claude".into(), format!("{home}/.claude/local/claude")];
    places.into_iter().find(|path| std::fs::metadata(path).is_ok_and(|file| file.is_file() && file.permissions().mode() & 0o111 != 0))
}

pub fn arguments(setup: &Setup) -> Vec<String> {
    ["-p", "--model", &setup.model, "--effort", &setup.effort, "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
     "--tools", "", "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence", "--system-prompt", &setup.prompt]
        .map(String::from).to_vec()
}

/// Only what Claude Code needs. API keys are left out on purpose, so usage goes to the plan.
pub fn environment(all: impl Iterator<Item = (String, String)>, home: &str) -> Vec<(String, String)> {
    let mut kept: Vec<_> = all.filter(|(name, _)| ["HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG"].contains(&name.as_str())).collect();
    kept.push(("PATH".into(), format!("{home}/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin")));
    kept
}

pub fn explain(problem: &str) -> Fail {
    let lower = problem.to_lowercase();
    if ["authenticate", "auth login", "/login", "not logged in", "oauth"].iter().any(|sign| lower.contains(sign)) { return Fail::NeedsLogin }
    let trimmed = problem.trim();
    Fail::Failed(if trimmed.is_empty() { "Claude Code closed without an answer.".into() } else { trimmed.into() })
}

struct Live {
    child: Child,
    input: Sender<Vec<u8>>,
    setup: Setup,
}

/// Owns the Claude Code process. Everything happens on one thread, in the order it was asked.
struct Worker {
    program: Option<String>,
    home: String,
    timeout: Duration,
    sender: Sender<Message>,
    live: Option<Live>,
    greeted: bool,
    generation: u64,
    errors: Vec<u8>,
    waiting: Option<(Answer, Instant)>,
    exited: Option<Instant>,
    history: Vec<(&'static str, String)>,
    /// When Claude was told to drop an answer that hasn't ended yet, and how many of those there are.
    dropping: Option<(usize, Instant)>,
    /// The open question, in case Claude Code must be started again for it.
    open: Option<(String, Option<Vec<u8>>)>,
    /// How many pictures the running process has been sent.
    pictures: usize,
}

impl Worker {
    fn run(&mut self, inbox: Receiver<Message>) {
        loop {
            // At rest this sleeps until something arrives. Only an open question needs checks in between.
            let message = match &self.waiting {
                None => match inbox.recv() {
                    Ok(message) => Some(message),
                    Err(_) => return,
                },
                Some((_, deadline)) => match inbox.recv_timeout(deadline.saturating_duration_since(Instant::now()).min(Duration::from_millis(50))) {
                    Ok(message) => Some(message),
                    Err(RecvTimeoutError::Timeout) => None,
                    Err(RecvTimeoutError::Disconnected) => return,
                },
            };
            match message {
                Some(Message::Quit) => return self.shut_down(Fail::Stopped),
                Some(message) => self.handle(message),
                None => {}
            }
            self.check();
        }
    }

    fn handle(&mut self, message: Message) {
        match message {
            Message::Ask { text, jpeg, setup, answer } => self.ask(text, jpeg, setup, answer),
            Message::Warm(setup) => {
                // Every picture stays in Claude Code's memory and slows the next answer. A fresh start keeps the words.
                if self.waiting.is_none() && (self.pictures >= 6 || !self.runs(&setup)) {
                    self.shut_down(Fail::Stopped);
                    let _ = self.launch(setup);
                }
            }
            Message::Stop => self.interrupt(),
            Message::Forget => {
                self.shut_down(Fail::Stopped);
                self.history.clear();
            }
            Message::Line(from, line) if from == self.generation => self.receive(&line),
            Message::Errors(from, data) if from == self.generation => {
                self.errors.extend(data);
                let extra = self.errors.len().saturating_sub(4000);
                self.errors.drain(..extra);
            }
            _ => {}
        }
    }

    /// Notices a process that has gone, or one that takes too long.
    fn check(&mut self) {
        let Some((_, deadline)) = &self.waiting else { return };
        let deadline = *deadline;
        // It didn't let go of the old answer, so it is started again for the new question.
        if self.dropping.is_some_and(|(_, when)| when.elapsed() > Duration::from_millis(1500)) {
            let Some(setup) = self.live.as_ref().map(|live| live.setup.clone()) else { return };
            self.close();
            match self.launch(setup) {
                Ok(()) => self.deliver(),
                Err(why) => if let Some((waiting, _)) = self.waiting.take() { waiting.send(Err(why)) },
            }
            return;
        }
        if Instant::now() >= deadline { return self.shut_down(Fail::TimedOut) }
        if self.exited.is_none() && self.live.as_mut().is_some_and(|live| !matches!(live.child.try_wait(), Ok(None))) { self.exited = Some(Instant::now()) }
        // A moment for the last output to arrive before calling it a failure.
        if self.exited.is_some_and(|when| when.elapsed() > Duration::from_millis(200)) {
            let errors = String::from_utf8_lossy(&self.errors[self.errors.len().saturating_sub(400)..]).into_owned();
            self.shut_down(explain(&errors));
        }
    }

    fn runs(&mut self, setup: &Setup) -> bool {
        self.live.as_mut().is_some_and(|live| live.setup == *setup && matches!(live.child.try_wait(), Ok(None)))
    }

    fn ask(&mut self, question: String, jpeg: Option<Vec<u8>>, setup: Setup, answer: Answer) {
        if self.waiting.is_some() { return answer.send(Err(Fail::Failed("Claude is still answering.".into()))) }
        if !self.runs(&setup) {
            self.shut_down(Fail::Stopped);
            if let Err(why) = self.launch(setup) { return answer.send(Err(why)) }
        }
        self.waiting = Some((answer, Instant::now() + self.timeout));
        self.open = Some((question.clone(), jpeg));
        self.deliver();
        let skip = question.chars().count().saturating_sub(2000);
        self.history.push(("Jarvis", question.chars().skip(skip).collect()));
    }

    /// Sends the open question. A fresh process first gets the conversation so far.
    fn deliver(&mut self) {
        let Some((question, jpeg)) = &self.open else { return };
        let mut question = question.clone();
        if !self.greeted {
            self.greeted = true;
            if !self.history.is_empty() {
                let recent = &self.history[self.history.len().saturating_sub(24)..];
                let past: Vec<String> = recent.iter().map(|(who, what)| format!("{who}: {what}")).collect();
                question = format!("Earlier in this conversation:\n{}\n\nNow:\n{question}", past.join("\n"));
            }
        }
        let mut content = Vec::new();
        if let Some(jpeg) = jpeg {
            self.pictures += 1;
            let source = object([("type", text("base64")), ("media_type", text("image/jpeg")), ("data", text(base64(jpeg)))]);
            content.push(object([("type", text("image")), ("source", source)]));
        }
        content.push(object([("type", text("text")), ("text", text(question))]));
        let mut line = object([("type", text("user")), ("message", object([("role", text("user")), ("content", Json::Arr(content))]))]).write();
        line.push('\n');
        // If the process has already gone, `check` reports why.
        if let Some(live) = &self.live { let _ = live.input.send(line.into_bytes()); }
    }

    fn launch(&mut self, setup: Setup) -> Result<(), Fail> {
        let program = self.program.as_ref().ok_or(Fail::NotInstalled)?;
        let broken = |error: std::io::Error| Fail::Failed(format!("Claude Code didn't start: {error}"));
        let folder = std::env::temp_dir().join("kestrel-empty");
        std::fs::create_dir_all(&folder).map_err(broken)?;
        let all = std::env::vars_os().filter_map(|(name, value)| Some((name.into_string().ok()?, value.into_string().ok()?)));
        let mut child = Command::new(program).args(arguments(&setup)).env_clear().envs(environment(all, &self.home)).current_dir(folder)
            .stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().map_err(broken)?;

        self.generation += 1;
        self.greeted = false;
        self.pictures = 0;
        self.errors.clear();
        self.exited = None;
        let mine = self.generation;
        let (mut stdin, stdout, mut stderr) = (child.stdin.take().unwrap(), child.stdout.take().unwrap(), child.stderr.take().unwrap());
        // Pictures are bigger than a pipe holds, so writing has its own thread and a Stop never has to wait for it.
        let (input, lines) = channel::<Vec<u8>>();
        thread::spawn(move || for line in lines { if stdin.write_all(&line).is_err() { break } });
        let sender = self.sender.clone();
        thread::spawn(move || {
            for line in BufReader::new(stdout).split(b'\n') {
                let Ok(line) = line else { break };
                if sender.send(Message::Line(mine, line)).is_err() { break }
            }
        });
        let sender = self.sender.clone();
        thread::spawn(move || {
            let mut data = [0; 4096];
            while let Ok(count @ 1..) = stderr.read(&mut data) {
                if sender.send(Message::Errors(mine, data[..count].to_vec())).is_err() { break }
            }
        });
        self.live = Some(Live { child, input, setup });
        Ok(())
    }

    fn receive(&mut self, line: &[u8]) {
        let Some(event) = Json::read(&String::from_utf8_lossy(line)) else { return };
        if event.str("type") != Some("result") { return }
        if let Some((count, when)) = self.dropping {
            self.dropping = (count > 1).then_some((count - 1, when));
            return;
        }
        self.open = None;
        let answer = event.str("result").unwrap_or("").to_string();
        if event.flag("is_error") || answer.is_empty() { return self.shut_down(explain(&answer)) }
        self.history.push(("You", answer.chars().take(2000).collect()));
        if let Some((waiting, _)) = self.waiting.take() { waiting.send(Ok(answer)) }
    }

    /// Ends the current answer but keeps Claude Code running, which saves about a second for the next question.
    fn interrupt(&mut self) {
        let Some((waiting, _)) = self.waiting.take() else { return };
        self.open = None;
        if let Some(live) = &self.live {
            let request = object([("type", text("control_request")), ("request_id", text(format!("stop-{}", self.history.len()))), ("request", object([("subtype", text("interrupt"))]))]);
            let _ = live.input.send((request.write() + "\n").into_bytes());
            self.dropping = Some((self.dropping.map_or(0, |(count, _)| count) + 1, Instant::now()));
        }
        waiting.send(Err(Fail::Stopped));
    }

    fn close(&mut self) {
        self.generation += 1;
        self.exited = None;
        self.dropping = None;
        if let Some(live) = self.live.take() { end(live.child) }
    }

    fn shut_down(&mut self, why: Fail) {
        self.close();
        self.open = None;
        if let Some((waiting, _)) = self.waiting.take() { waiting.send(Err(why)) }
    }
}

/// Asks the process to end, and makes it end if it doesn't within two seconds.
fn end(mut child: Child) {
    extern "C" { fn kill(pid: i32, signal: i32) -> i32; }
    if !matches!(child.try_wait(), Ok(None)) { return }
    // Safe: the child hasn't been collected yet, so this number is still its own.
    unsafe { kill(child.id() as i32, 15) };
    thread::spawn(move || {
        for _ in 0..40 {
            if !matches!(child.try_wait(), Ok(None)) { return }
            thread::sleep(Duration::from_millis(50));
        }
        let _ = child.kill();
        let _ = child.wait();
    });
}

pub fn base64(data: &[u8]) -> String {
    const LETTERS: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(data.len().div_ceil(3) * 4);
    for group in data.chunks(3) {
        let bits = (group[0] as u32) << 16 | (*group.get(1).unwrap_or(&0) as u32) << 8 | *group.get(2).unwrap_or(&0) as u32;
        for place in 0..4 {
            out.push(if place <= group.len() { LETTERS[(bits >> (18 - 6 * place) & 63) as usize] as char } else { '=' });
        }
    }
    out
}
