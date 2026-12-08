# Changelog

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
