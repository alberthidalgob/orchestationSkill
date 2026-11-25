#!/usr/bin/env bash
# Compatibility entry point for installed settings.
script=${BASH_SOURCE[0]}
[[ $script == */* ]] || script=./$script
exec "$BASH" "${script%/*}/guard.sh" --only records "$@"
