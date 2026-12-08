#!/bin/sh
# Exemple : met chaque mot en Majuscule Initiale (remplace la sélection).
sed -E 's/(^|[^[:alpha:]])([[:alpha:]])/\1\u\2/g'
