#!/bin/sh
# Exemple : ajoute la sélection à une note de capture (adapter le chemin).
note="$HOME/Notes/Inbox.md"
mkdir -p "$(dirname "$note")"
printf '\n- %s — %s\n' "$(date '+%Y-%m-%d %H:%M')" "$OMABLIP_TEXT" >> "$note"
notify-send -a omablip "Ajouté à $(basename "$note")"
