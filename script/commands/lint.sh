# shellcheck disable=SC2034
DESC_lint="Run ShellCheck, Lua, JS, Python, and JSON checks inside an offline Docker container."
# shellcheck disable=SC2034
DETAIL_lint="Runs shellcheck on run.sh, script/**/*.sh, and hooks; luac -p on Lua files; node --check on JS/CJS files; Python AST checks on Python scripts; and jq validation on manifest.json — strictly offline with host UID/GID."

cmd_lint() {
  # shellcheck disable=SC2016
  run_tool_container lint bash -euo pipefail -c '
    echo "-> Checking shell scripts (bash -n & shellcheck)"
    shopt -s globstar nullglob
    shell_files=(run.sh script/lib/*.sh script/commands/*.sh hooks/post-update.d/*)
    for f in "${shell_files[@]}"; do
      [ -f "$f" ] || continue
      bash -n "$f"
    done
    # Exclude script/lib/tui.sh from shellcheck (copied verbatim from project-runner template).
    sc_files=(run.sh script/lib/docker.sh script/lib/host.sh script/commands/*.sh hooks/post-update.d/*)
    shellcheck -x -s bash -e SC1090,SC1091 "${sc_files[@]}"

    echo "-> Checking Lua syntax (luac -p)"
    for f in layouts/*.lua tests/*.lua; do
      [ -f "$f" ] || continue
      luac -p "$f"
    done

    echo "-> Checking JS / CJS syntax (node --check)"
    for f in tests/*.cjs; do
      [ -f "$f" ] || continue
      node --check "$f"
    done
    for f in lib/*.js; do
      [ -f "$f" ] || continue
      node -e "
        const fs = require(\"fs\");
        const vm = require(\"vm\");
        const src = fs.readFileSync(process.argv[1], \"utf8\").replace(/^\.pragma library\s*/, \"\");
        new vm.Script(src, { filename: process.argv[1] });
      " "$f"
    done

    echo "-> Checking Python syntax"
    for f in scripts/*.py tests/*.py; do
      [ -f "$f" ] || continue
      python3 -B -c "import ast, sys; ast.parse(open(sys.argv[1], encoding=\"utf-8\").read(), filename=sys.argv[1])" "$f"
    done

    echo "-> Checking manifest.json"
    jq empty manifest.json
  '
}
