#!/usr/bin/env bash
# Exercise installation and switching in a disposable project without fetching.
set -euo pipefail
cd "$(dirname "$0")/.."
bash tools/pstack.sh verify
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
project="$tmp/ring bus"
pin=$(readlink vendor/pstack)
mkdir -p "$project"/{tools,.codex,.agents/skills,vendor/.pstack,hardware-knowledge,rtl/nested}
cp .ring-bus-root "$project"
cp tools/pstack.sh "$project/tools/"
cp .codex/hooks.json "$project/.codex/"
cp -R .agents/playbooks "$project/.agents/"
cp -R .agents/skills/{hardware-principles,maintain-hardware-knowledge} "$project/.agents/skills/"
cp hardware-knowledge/knowledge.py "$project/hardware-knowledge/"
cp -a vendor/pstack "$project/vendor/"
cp -a "vendor/${pin%/plugins/pstack}" "$project/vendor/.pstack/"
cd "$project"

sha256sum .agents/playbooks/rtl.md .agents/skills/*/SKILL.md > "$tmp/original"
ln -s ../../vendor/pstack/skills/obsolete .agents/skills/obsolete
bash tools/pstack.sh install
[[ ! -L .agents/skills/obsolete ]]
bash tools/pstack.sh install
bash tools/pstack.sh verify
sha256sum -c "$tmp/original"
hook=$(jq -er '.hooks.SessionStart[0].hooks[0].command' .codex/hooks.json)
for cwd in . rtl/nested; do
  (cd "$cwd"; PSTACK_SESSION_HOOK=on sh -c "$hook") > "$tmp/context"
  cmp vendor/pstack/hooks/session-start-context.md "$tmp/context"
  [[ -z $(cd "$cwd"; PSTACK_SESSION_HOOK=off sh -c "$hook") ]]
done

old=${pin#*.pstack/pstack-claude-}
old=${old%%/*}
next=1111111111111111111111111111111111111111
candidate=vendor/.pstack/pstack-claude-$next
cp -a "vendor/${pin%/plugins/pstack}" "$candidate"
expect_rejection() {
  if bash tools/pstack.sh update "$next" >"$tmp/log" 2>&1; then
    echo 'Invalid update accepted' >&2
    exit 1
  fi
  grep -F "$1" "$tmp/log"
  [[ $(readlink vendor/pstack) == "$pin" ]]
}
base=plugins/pstack/skills/poteto-mode/playbooks/feature.md
sed -i 's/Delegate code-writing/Implement the change/' "$candidate/$base"
expect_rejection 'Delegate code-writing'
cp "vendor/$pin/skills/poteto-mode/playbooks/feature.md" "$candidate/$base"
mkdir "$candidate/plugins/pstack/skills/hardware-principles"
touch "$candidate/plugins/pstack/skills/hardware-principles/SKILL.md"
expect_rejection 'Skill name already in use'
mv "$candidate/plugins/pstack/skills/hardware-principles" "$candidate/plugins/pstack/skills/new-skill"
bash tools/pstack.sh update "$next"
[[ -f .agents/skills/new-skill/SKILL.md ]]
bash tools/pstack.sh update "$old"
[[ ! -L .agents/skills/new-skill && $(readlink vendor/pstack) == "$pin" ]]
sha256sum -c "$tmp/original"
echo 'Project-only pstack checks passed.'
