# Changelog

## 0.5.0 — 2026-12-09

- **Show in Files**: on a path, opens its folder in the file manager with the file or folder selected (through the standard FileManager1 interface, or the folder with `xdg-open` otherwise). A notification says when the path does not exist.
- Secrets marked by password managers (`x-kde-passwordmanagerhint`) are left alone: a selection carrying the mark never shows the bar or reaches omablip, and **Paste as plain text** pastes such a clipboard as is rather than copying it again without the mark.

## 0.4.2 — 2026-12-09

Security hardening:

- The selected text no longer appears on any command line (where other accounts on the machine could read it with `ps`): it reaches the AI helper, the Obsidian helper, custom actions, the editor and the clipboard through the `OMABLIP_TEXT` environment variable or standard input. The API key no longer appears on curl's command line either.
- **Open** recognizes an email address only when it is a plain address: text such as `x@y.com?attach=…` no longer opens a mail draft with extra parameters.
- Selections saved for the editor are readable only by you and deleted after 7 days.
- The settings warn when the Ollama host or the custom server is a plain `http://` address on another machine, where the selection and the API key would travel unencrypted.
- Custom actions still get the text on standard input and in `$OMABLIP_TEXT`, as before.

## 0.4.1 — 2026-12-09

- Fixes a "binding loop" warning in the shell log, from the key hint under the strip.

## 0.4.0 — 2026-12-09

- **Renamed omablip** (formerly omapop), to avoid a clash with another plugin of that name. The plugin ID is now `io.github.snouhaud.omablip`, the global shortcuts `omablip:show` and `omablip:click`, custom actions receive `$OMABLIP_TEXT`, and settings and actions live in `~/.config/omablip/`.
- To upgrade from omapop: `omarchy plugin remove io.github.snouhaud.omapop`, then install omablip, and move `~/.config/omapop` to `~/.config/omablip` to keep your settings and actions.
- README: how to remove the plugin.

## 0.3.0 — 2026-12-08

- **Keyboard shortcut**: Super+Alt+P shows the bar for the selected text, or the paste bar when nothing is selected. The bar then takes the keyboard: ←/→ or Tab to move, 1–9 to pick, Enter to run, Esc to close; on an AI answer, Enter replaces and C copies. The digits follow the keys' position, so they work on any layout, AZERTY included. The key can be changed or turned off in the settings, or bound by hand to `omablip:show`.
- **New look, in Omarchy's style**: the popup now uses the theme's popup background and border, Hyprland's corner rounding and the shell's highlight. By default it is a strip of icons, with the hovered or selected action's name underneath (an excerpt of the selection when nothing is hovered).
- **Bar style** setting: *Icons* (default) or *Text*, for the previous row of words.
- README: new screenshots, and one of the keyboard mode.

## 0.2.1 — 2026-12-08

- The bar no longer pops up when the shell starts (or when omablip resumes): the selection already there at that moment is not treated as a new one.

## 0.2.0 — 2026-12-08

- AI actions keep the layout: every line break, empty line, list bullet and indentation comes back as it was (fix, translate, rephrase work line by line).
- The selection's leading and trailing whitespace is put back around the answer, so **Replace** no longer drops the final line break.
- Translate is more reliable: the model first identifies the language, then picks the target (the fallback language when the text is already in the target one).
- README: screenshots of the bar and of an AI correction.

## 0.1.0 — 2026-12-08

First version.

- Action bar above selected text (Wayland primary selection), never taking keyboard focus.
- Long press to paste, and paste as plain text (works in GTK apps too).
- Copy, cut, paste, search, web translation, open links / email addresses / paths.
- AI actions (translate, rephrase, fix, summarize) with an Omarchy local model, Ollama or any OpenAI-compatible server; never a cloud model in automatic mode.
- Send to an editor (kakko) or append to an Obsidian note; custom actions from `~/.config/omablip/actions`.
- Settings in the bar widget's card, saved in `~/.config/omablip/settings.json`; French and English.
