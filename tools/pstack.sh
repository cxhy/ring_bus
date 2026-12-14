#!/usr/bin/env bash
# A relative pin and a local snapshot keep the Codex trial inside ring_bus.
set -eo pipefail
cd "$(dirname "$0")/.."
repo=https://github.com/michael-denyer/pstack-claude
cache=vendor/.pstack
links=.agents/skills
prefix=../../vendor/pstack/skills
mode=${1:-check}
fail() { echo "$*" >&2; exit 1; }

case "$mode" in
  check|install|verify) [[ $# -le 1 ]] || fail 'Unexpected argument' ;;
  update) [[ $# -le 2 ]] || fail 'Expected at most one commit' ;;
  *) fail 'Usage: bash tools/pstack.sh check|install|verify|update [commit]' ;;
esac

[[ -f .ring-bus-root && ! -L $links && ! -L .agents && ! -L vendor && ! -L $cache ]] ||
  fail 'Expected a local ring_bus tree'
if [[ $mode == install || $mode == update ]]; then
  mkdir -p "$cache" "$links"
  exec 9<"$cache"
  flock 9
fi

pin=$(readlink vendor/pstack) || fail 'Missing vendor/pstack pin'
[[ $pin =~ ^\.pstack/pstack-claude-([0-9a-f]{40})/plugins/pstack$ ]] ||
  fail "Invalid pstack-claude pin: $pin"
installed=${BASH_REMATCH[1]}
revision=$installed
if [[ $mode == check || $mode == update ]]; then
  revision=${2:-$(git ls-remote --exit-code "$repo.git" refs/heads/main | cut -f1)}
  [[ $revision =~ ^[0-9a-f]{40}$ ]] || fail 'Expected a full commit SHA'
  if [[ $mode == check ]]; then
    printf 'Pinned:   %s\nUpstream: %s\n' "$installed" "$revision"
    if [[ $revision != "$installed" ]]; then echo "Changes: $repo/compare/$installed...$revision"; fi
    exit 0
  fi
fi

snapshot="$cache/pstack-claude-$revision"
plugin="$snapshot/plugins/pstack"
if [[ $mode != verify ]]; then
  stage=$(mktemp -d "$cache/.stage.XXXXXXXX")
  trap 'rm -rf -- "$stage"' EXIT
  if [[ ! -d $snapshot ]]; then
    git init -q "$stage/source"
    git -C "$stage/source" fetch -q --depth=1 "$repo.git" "$revision"
    [[ $(git -C "$stage/source" rev-parse FETCH_HEAD) == "$revision" ]] || fail 'Unexpected upstream commit'
    mkdir "$stage/package"
    git -C "$stage/source" archive "$revision" plugins/pstack 'LICENSE*' 'NOTICE*' VERSION |
      tar -x -C "$stage/package"
    mv -T "$stage/package" "$snapshot"
  fi
fi
[[ -d $plugin && $(realpath "$plugin") == "$PWD/$plugin" ]] || fail 'Run bash tools/pstack.sh install'
version=$(jq -er 'select(.name == "pstack" and .hooks == "./hooks/codex-hooks.json") | .version' "$plugin/.codex-plugin/plugin.json")
[[ $version == "$(cat "$snapshot/VERSION")" ]] || fail 'Inconsistent upstream version'
poteto="$plugin/skills/poteto-mode"
for file in "$poteto"/{SKILL.md,worker.md,references/codex-tools.md,scripts/check-playbooks.mjs} \
            "$plugin"/hooks/{session-start.sh,session-start-context.md} \
            .agents/playbooks/rtl.md .codex/hooks.json \
            "$links"/{hardware-principles,maintain-hardware-knowledge}/SKILL.md \
            hardware-knowledge/knowledge.py; do
  [[ -s $file && $(realpath "$file") == "$PWD/$file" ]] || fail "Missing or non-local file: $file"
done
jq -e --slurpfile upstream "$plugin/hooks/codex-hooks.json" '
  .hooks.SessionStart[0].matcher == $upstream[0].hooks.SessionStart[0].matcher and
  (.hooks.SessionStart[0].hooks[0].command | contains("hooks/session-start.sh"))' \
  .codex/hooks.json >/dev/null || fail 'Review local SessionStart hook'
if [[ -s ${NVM_DIR:-$HOME/.config/nvm}/nvm.sh ]]; then
  source "${NVM_DIR:-$HOME/.config/nvm}/nvm.sh"
  if [[ -f .nvmrc ]]; then nvm use --silent; fi
fi
HOME="$PWD" node "$poteto/scripts/check-playbooks.mjs"

# Only reconcile links owned by this installer. Local skills remain independent.
entries=("$plugin"/skills/*/SKILL.md)
missing=()
obsolete=()
for entry in "${entries[@]}"; do
  name=$(basename "$(dirname "$entry")")
  link="$links/$name"
  if [[ -e $link || -L $link ]]; then
    [[ $(readlink "$link" || true) == "$prefix/$name" ]] || fail "Skill name already in use: $link"
  else
    missing+=("$name")
  fi
done
for link in "$links"/*; do
  [[ -L $link ]] || continue
  name=${link##*/}
  if [[ $(readlink "$link") == "$prefix/$name" && ! -f "$plugin/skills/$name/SKILL.md" ]]; then
    obsolete+=("$link")
  fi
done
if [[ $mode == verify ]]; then
  (( ${#missing[@]} + ${#obsolete[@]} == 0 )) || fail "Missing: ${missing[*]}  Obsolete: ${obsolete[*]}"
else
  if [[ $installed != "$revision" ]]; then
    ln -s "${plugin#vendor/}" "$stage/current"
    mv -Tf "$stage/current" vendor/pstack
  fi
  for name in "${missing[@]}"; do ln -sT "$prefix/$name" "$links/$name"; done
  for link in "${obsolete[@]}"; do unlink "$link"; done
fi
printf 'pstack-claude %s (%s) · %s local skills\n' "$version" "$revision" "${#entries[@]}"
