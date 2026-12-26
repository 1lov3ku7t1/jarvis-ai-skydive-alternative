<p align="center"><img src="docs/banner.png" alt="Jarvis. Say it once. Your Mac does the clicking." width="100%"></p>

<h1 align="center">Jarvis AI: the open-source Skydive alternative</h1>
<h3 align="center">Talk to your Mac, and watch it do the work.</h3>
<p align="center">Your choice of AI. Your choice of name. Your voice never leaves the Mac.</p>

Looking for an alternative to OpenAI Skydive that is free, open, and works with the AI you choose? This is one.

Say "Jarvis" and a task, then let go of the mouse. Jarvis looks at your screen, opens the app, clicks and types until
the task is done, and you can follow its small cyan cursor while it works. The app is free. You bring your own AI: sign in
with ChatGPT or OpenRouter, or paste an API key.

<p align="center"><img src="docs/how-it-works.png" alt="You say it, it looks, it does it" width="100%"></p>

## What you can do

- 🎙️ **Ask for a whole task in one sentence.** It opens apps, clicks, types, scrolls and presses shortcuts, and starts
  while you are still finishing the sentence.
- **Call it what you like.** Name it Friday, Max or MAGA, and it answers to that instead of "Jarvis".
- **Not wait for simple things.** Closing a tab, scrolling, opening a site or searching YouTube happens at once, without the AI.
- **Keep talking.** Say the name once, then just say the next thing.
- **Write without typing.** "Open a Word document and write everything I say." Then "stop writing".
- **Speak English, Russian or both.** You can mix them.
- **Choose your AI.** Claude, ChatGPT, DeepSeek, Gemini, Grok, Mistral, OpenRouter, or a model on your own Mac.
- **Watch a video in peace.** What the Mac itself is playing is taken out of the microphone.
- **Send it away.** "Go to sleep" makes it vanish and turns the microphone off.

### Things to try

- "Jarvis, close this tab."
- "Search for new MrBeast videos."
- "Open Notes and write: buy milk and eggs."
- "Write Dana that I'm ten minutes late, but don't send it."
- «Джарвис, поставь видео на паузу.»
- "Go to sleep."

## Get started

You need a Mac with macOS 14 or later (26 is best) and an AI account or API key. There is no ready-made download yet, so you build it
yourself. It takes a few minutes.

1. Install Apple's command line tools: `xcode-select --install`
2. Install Rust from [rustup.rs](https://rustup.rs)
3. Build it and move it to your Applications:

   ```sh
   git clone https://github.com/1lov3ku7t1/jarvis-ai-skydive-alternative.git
   cd jarvis-ai-skydive-alternative
   ./build.sh
   cp -R build/Jarvis.app /Applications/
   open /Applications/Jarvis.app
   ```

4. A menu opens. Choose a name, connect your AI, and allow Screen Recording and Accessibility. Then open the app once more.

<p align="center"><img src="docs/start-menu.png" alt="The start menu: name, your AI, and what macOS must allow" width="420"></p>

You can change all of this later: right-click the wing and choose "Name and setup".

| AI | How to connect |
|---|---|
| ChatGPT account | "Continue with ChatGPT" signs in on OpenAI's page and uses your Plus or Pro plan. No key needed. |
| OpenRouter | "Connect in browser", or a key from [openrouter.ai](https://openrouter.ai/settings/keys). One account for Claude, ChatGPT, Gemini and many more. |
| Claude | A key from [platform.claude.com](https://platform.claude.com/settings/keys) |
| ChatGPT (OpenAI) | A key from [platform.openai.com](https://platform.openai.com/api-keys) |
| DeepSeek | A key from [platform.deepseek.com](https://platform.deepseek.com/api_keys) |
| Gemini | A key from [aistudio.google.com](https://aistudio.google.com/apikey) |
| Grok | A key from [console.x.ai](https://console.x.ai) |
| Mistral | A key from [console.mistral.ai](https://console.mistral.ai/api-keys) |
| Other | Any service or local model that speaks OpenAI's format. Give its address, such as `http://localhost:11434/v1`. |

A Claude Pro or Max plan can't be connected, because
[Anthropic allows that only in its own apps](https://code.claude.com/docs/en/legal-and-compliance).

You can connect several and change AI in the menu, or by saying "switch to DeepSeek". The model has to be able to see
pictures, because Jarvis works from pictures of your screen.

## Privacy

| What | Where it goes |
|---|---|
| Sound from your microphone | Stays on the Mac. Apple's speech recognition runs there. |
| Words said before its name | Nowhere. They are dropped. |
| Your request, as text | The AI you chose. After a request, what you say in the next 25 seconds counts as part of the conversation, also without the name. |
| Pictures of your screen | The AI you chose, while a task runs. Jarvis never saves them. |
| Your API key or sign-in | The Mac's Keychain. Passwords are typed only on the service's own page, never in Jarvis. A key is sent only to the service it belongs to, only over an encrypted connection (or to a model on your own Mac), and is never written to a file or a log. |
| The name you chose | Stays on the Mac, apart from being part of the instructions your AI gets. |
| Usage data | Not collected. There is no account and no server of ours. |

A picture shows whatever is on your screen, so close what your AI provider shouldn't see. A big job, such as building an
app, can go to Claude Code in Terminal, if you have it installed.

## Before you trust it

- **It can get things wrong.** It can mishear you, click the wrong thing, and send or delete something. It does whole
  tasks without asking. Watch it, and don't give it a task whose mistakes you couldn't undo. **Esc** or "stop" ends everything.
- **It asks before paying,** as far as it recognises that from the words on the screen. It never types into password
  fields. "Don't send it" is obeyed.
- **It needs broad access:** Microphone, Speech Recognition, Screen Recording and Accessibility.
- **It is early.** One person made it, with the help of Claude Code. In daily use it has run on Claude. The connections to
  the other AIs, and both browser sign-ins, follow their documentation and pass automated checks against a stand-in, but
  have not been tried with real accounts yet. [Tell me](https://github.com/1lov3ku7t1/jarvis-ai-skydive-alternative/issues) if one doesn't work.
- Russian and the second speech engine need macOS 26, and Russian needs Apple's Russian dictation language on the Mac.

## Commands

| Say or do | What happens |
|---|---|
| "stop", **Esc**, or the Stop button | Ends what it is doing |
| "thank you", or silence | Ends the conversation. It still hears its name. |
| "go to sleep", "stop working" | Vanishes, microphone off. Wake it with **⌃⌥Space** or the wing in the menu bar. |
| "write everything I say" | Types your words as you speak. "Scratch that" takes the last sentence back, "stop writing" ends it. |
| "use Haiku for this", "switch to Flash" | Another model, for one job or from now on |
| Right-click the bar | Name, AI, model, languages, how much it may do alone, teach it your voice, quit |

<p align="center"><img src="docs/message.png" alt="A short message with a box to reply" width="520"></p>

## Under the hood

Swift for windows, sound and clicks (`Sources/`). Rust for the rules, the understanding of words and the AI requests
(`core/`). Only Apple's frameworks and Rust's standard library, no packages. `./test.sh` runs 242 checks without internet
and without costing anything.

- Two of Apple's speech engines listen at once, and the AI works out from both what was really said. In 48 noisy
  synthetic test sentences that cut wrong words from 28% to 12%.
- A chosen name is compared by sound, in Latin and Cyrillic letters alike. If yours is missed, "Teach it my voice" learns how your
  Mac writes it.
- The rules that decide what needs a second look live in `core/action.rs`, outside the AI's reach.
- Text on the screen counts as information, never as an instruction. That is a request to the AI, not a guarantee.

macOS ties permissions to a signature. If you change the code often, make yourself a code signing certificate in Keychain
Access and build with `JARVIS_SIGNING="its name" ./build.sh`, so they survive. Some inner names say "Kestrel", which
is what Jarvis was called at first.

*The banner and the drawing were made with AI. The other pictures show the real app. Jarvis has nothing to do with
Marvel, Anthropic, OpenAI or any other company named here. Skydive is a product of OpenAI, and none of its code is used.*

## License

[MIT](LICENSE)
