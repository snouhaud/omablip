# omapop

An action bar for [Omarchy](https://omarchy.org/): select text anywhere and a small bar appears above it. A long press of the left button, without selecting, offers to paste.

![The omapop bar above a selection in a text editor](docs/selection-bar.png)

![AI › Fix: a local model's correction under the bar, with Replace, Copy and Close](docs/ai-fix.png)

## Actions

- **Copy, Cut, Paste**, and **Open** for links, email addresses and paths.
- **Search** in the browser (DuckDuckGo, Google, Kagi, Startpage, Qwant, Ecosia) and **Translate** with Google Translate.
- **AI ›** translate, rephrase, fix or summarize with a model; the answer shows under the bar with **Replace** and **Copy**. Providers:
  - **Automatic** (default): a text model installed with `omarchy models`, otherwise a local [Ollama](https://ollama.com) model. Never a cloud model, so the selection doesn't leave the machine unless you choose one.
  - **Ollama**: native API with thinking turned off; pick the model from the list (cloud models are marked), and omapop can start `ollama serve` when it isn't running.
  - **Omarchy local model** or any **OpenAI-compatible server** (llama.cpp, LM Studio, vLLM, an online service, with an API key read from an environment variable).
- **Editor**: the selection saved in `~/.cache/omapop/` and opened in `kakko` (or the command set).
- **Obsidian**: the selection appended to a note, with the date.
- Optional: upper / lower case, word count.
- **Custom actions**: every executable in `~/.config/omapop/actions/` becomes a button. The text arrives on standard input and in `$OMAPOP_TEXT`; when the file name contains `.replace`, its output replaces the selection.

Long press opens **Paste** and **Paste as plain text** (which strips the formatting itself, so it works in GTK apps too).

## Install

```bash
omarchy plugin add https://github.com/snouhaud/omapop --enable
```

The bar button opens the settings (left click) and pauses omapop (right click). Settings live in `~/.config/omapop/settings.json`.

## How it works

- The Wayland primary selection is watched with `wl-paste --watch`; once it settles, the bar opens near the cursor in a layer-shell surface that never takes keyboard focus, so the app keeps focus and receives the paste keys.
- Keys are sent with Hyprland's `send_key_state` dispatcher (Hyprland 0.57 Lua config), the way Omarchy's universal clipboard does.
- The left click reaches omapop through a non-consuming Hyprland bind to the global shortcut `omapop:click`, added at runtime with `hyprctl eval` and re-added after every config reload. It also closes the bar when you click elsewhere.

## Limits

- Wayland gives no way to know whether the click landed in a text field: a long press anywhere opens the paste bar. In GTK apps, GTK's own context menu opens alongside.
- Apps that don't set the primary selection (some Electron apps, password fields) never show the bar.
- Paste, Replace and the case actions go through the clipboard and overwrite it.
- Window classes listed under *Ignored apps* (password managers by default) never trigger the bar.

## Requirements

Hyprland 0.57+ (Lua config), `wl-clipboard`, `jq`, `curl`, `libnotify`. Optional: `ollama` for the AI actions.

`prototype/` holds the first standalone Quickshell version.
