# Changelog

## 0.3.0 — 2026-12-08

- **Keyboard shortcut**: Super+Alt+P shows the bar for the selected text, or the paste bar when nothing is selected. The bar then takes the keyboard: ←/→ or Tab to move, 1–9 to pick, Enter to run, Esc to close; on an AI answer, Enter replaces and C copies. The digits follow the keys' position, so they work on any layout, AZERTY included. The key can be changed or turned off in the settings, or bound by hand to `omapop:show`.
- **New look, in Omarchy's style**: the popup now uses the theme's popup background and border, Hyprland's corner rounding and the shell's highlight. By default it is a strip of icons, with the hovered or selected action's name underneath (an excerpt of the selection when nothing is hovered).
- **Bar style** setting: *Icons* (default) or *Text*, for the previous row of words.
- README: new screenshots, and one of the keyboard mode.

## 0.2.1 — 2026-12-08

- The bar no longer pops up when the shell starts (or when omapop resumes): the selection already there at that moment is not treated as a new one.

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
- Send to an editor (kakko) or append to an Obsidian note; custom actions from `~/.config/omapop/actions`.
- Settings in the bar widget's card, saved in `~/.config/omapop/settings.json`; French and English.
