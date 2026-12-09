# omablip

An action bar for [Omarchy](https://omarchy.org/): select text anywhere and a small strip of actions appears above it. **Super+Alt+P** opens it from the keyboard, and a long press of the left button, without selecting, offers to paste.

![The omablip strip above a selection in a text editor](docs/selection-bar.png)

![AI › Fix: a local model's correction under the strip, with Replace, Copy and Close](docs/ai-fix.png)

## Actions

- **Copy, Cut, Paste**, and **Open** for links, email addresses and paths; **Show in Files** opens a path's folder in the file manager with the item selected.
- **Search** in the browser (DuckDuckGo, Google, Kagi, Startpage, Qwant, Ecosia) and **Translate** with Google Translate.
- **AI ›** translate, rephrase, fix or summarize with a model; the answer shows under the bar with **Replace** and **Copy**. Providers:
  - **Automatic** (default): a text model installed with `omarchy models`, otherwise a local [Ollama](https://ollama.com) model. Never a cloud model, so the selection doesn't leave the machine unless you choose one.
  - **Ollama**: native API with thinking turned off; pick the model from the list (cloud models are marked), and omablip can start `ollama serve` when it isn't running.
  - **Omarchy local model** or any **OpenAI-compatible server** (llama.cpp, LM Studio, vLLM, an online service, with an API key read from an environment variable).
- **Editor**: the selection saved in `~/.cache/omablip/` (readable only by you, deleted after 7 days) and opened in `kakko` (or the command set).
- **Obsidian**: the selection appended to a note, with the date.
- Optional: upper / lower case, word count.
- **Custom actions**: every executable in `~/.config/omablip/actions/` becomes a button. The text arrives on standard input and in `$OMABLIP_TEXT`; when the file name contains `.replace`, its output replaces the selection.

Long press opens **Paste** and **Paste as plain text** (which strips the formatting itself, so it works in GTK apps too).

## Keyboard

**Super+Alt+P** shows the bar for the selected text, or the paste bar when nothing is selected. It opens at the mouse pointer, or in the middle of the window when the pointer is elsewhere, and takes the keyboard until it closes:

| Key | Action |
|---|---|
| ← → / Tab | Move between actions |
| 1–9 | Run that action |
| Enter | Run the selected action |
| Esc | Close (or go back from the AI page) |
| Enter / C | On an AI answer: Replace / Copy |

The digits follow the keys' position on the top row, so they work on any layout (AZERTY included, without Shift).

![The strip opened with Super+Alt+P: Search selected, its name and the keys underneath](docs/keyboard.png)

Change or clear the key in the settings, or bind it yourself in `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + ALT + P", "omablip", function() hl.dispatch(hl.dsp.global("omablip:show")) end)
```

## Look

The popup follows the Omarchy theme the way the shell's own menus do: popup background and border, Hyprland's corner rounding, the shell's highlight. **Bar style** in the settings switches between **Icons** (default: icons, with the action's name underneath) and **Text** (a row of words).

## Install

```bash
omarchy plugin add https://github.com/snouhaud/omablip --enable
```

The bar button opens the settings (left click) and pauses omablip (right click). Settings live in `~/.config/omablip/settings.json`.

## Remove

```bash
omarchy plugin remove io.github.snouhaud.omablip
```

The click and keyboard binds are added at runtime, so nothing stays in your Hyprland config; they go away at the next `hyprctl reload` or login. Delete `~/.config/omablip/` and `~/.cache/omablip/` to remove the settings, custom actions and saved selections.

## How it works

- The Wayland primary selection is watched with `wl-paste --watch`; once it settles, the bar opens near the cursor in a layer-shell surface that does not take keyboard focus, so the app keeps focus and receives the paste keys.
- Keys are sent with Hyprland's `send_key_state` dispatcher (Hyprland 0.57 Lua config), the way Omarchy's universal clipboard does.
- Opened from the keyboard, the bar takes keyboard focus; it closes before sending any key, and waits for Hyprland to give focus back to the window, as Omarchy's emoji picker does.
- The left click reaches omablip through a non-consuming Hyprland bind to the global shortcut `omablip:click` (and the keyboard shortcut through `omablip:show`), added at runtime with `hyprctl eval` and re-added after every config reload. It also closes the bar when you click elsewhere.

## Limits

- Wayland gives no way to know whether the click landed in a text field: a long press anywhere opens the paste bar.
- Apps that don't set the primary selection (some Electron apps, password fields) never show the bar.
- Paste, Replace and the case actions go through the clipboard and overwrite it.
- Window classes listed under *Ignored apps* (password managers by default) never trigger the bar.
- Text that a password manager marks as secret (the `x-kde-passwordmanagerhint` type, set by KeePassXC and others) is never read: no bar on a selected password, and **Paste as plain text** pastes it as is instead of copying it again without the mark, where a clipboard history would keep it.

## Requirements

Hyprland 0.57+ (Lua config), `wl-clipboard`, `jq`, `curl`, `libnotify`. Optional: `ollama` for the AI actions.

`prototype/` holds the first standalone Quickshell version.
