#!/bin/sh

set -eu

unset \
  GIT_ALTERNATE_OBJECT_DIRECTORIES \
  GIT_CEILING_DIRECTORIES \
  GIT_COMMON_DIR \
  GIT_CONFIG \
  GIT_CONFIG_COUNT \
  GIT_CONFIG_PARAMETERS \
  GIT_DIR \
  GIT_DISCOVERY_ACROSS_FILESYSTEM \
  GIT_GRAFT_FILE \
  GIT_IMPLICIT_WORK_TREE \
  GIT_INDEX_FILE \
  GIT_INTERNAL_SUPER_PREFIX \
  GIT_NAMESPACE \
  GIT_NO_REPLACE_OBJECTS \
  GIT_OBJECT_DIRECTORY \
  GIT_PREFIX \
  GIT_QUARANTINE_PATH \
  GIT_REPLACE_REF_BASE \
  GIT_SHALLOW_FILE \
  GIT_TEMPLATE_DIR \
  GIT_WORK_TREE

if [ "$#" -ne 3 ] && [ "$#" -ne 4 ]; then
  echo "usage: fetch-pinned-skill.sh <fetch-url> <ref> <commit> [public-directory]" >&2
  exit 64
fi

fetch_url=$1
pinned_ref=$2
expected_commit=$3
public_dir=${4-}

if [ -z "$fetch_url" ] || [ -z "$pinned_ref" ] || [ "$expected_commit" = 0000000000000000000000000000000000000000 ]; then
  echo "fetch URL, ref and a nonzero commit are required" >&2
  exit 65
fi
if printf '%s\n' "$fetch_url" | LC_ALL=C grep -Eiq \
  '^-|[[:cntrl:]?#]|example\.invalid|^[a-z0-9_-]+::|^(https?|git|file)://[^/]*@|^ssh://[^/]*:[^/]*@'; then
  echo "invalid or unconfigured repository address or embedded credentials" >&2
  exit 65
fi

case "$expected_commit" in
  *[!0-9a-f]*|'')
    echo "expected commit must be a lowercase hexadecimal SHA" >&2
    exit 65
    ;;
esac

if [ "${#expected_commit}" -ne 40 ]; then
  echo "expected commit must contain 40 hexadecimal characters" >&2
  exit 65
fi

resolve_directory() {
  (CDPATH= cd -P "$1" 2>/dev/null && pwd -P)
}

path_is_within() {
  candidate_path=$1
  parent_path=$2

  [ -n "$parent_path" ] || return 1
  if [ "$parent_path" = / ]; then
    case "$candidate_path" in
      /*) return 0 ;;
      *) return 1 ;;
    esac
  fi

  case "$candidate_path" in
    "$parent_path"|"$parent_path"/*) return 0 ;;
    *) return 1 ;;
  esac
}

script_dir=$(resolve_directory "$(dirname "$0")") || {
  echo "unable to resolve the loader directory" >&2
  exit 67
}

requested_temp=${TMPDIR:-/tmp}
system_temp=$(resolve_directory /tmp) || {
  echo "unable to resolve the system temporary directory" >&2
  exit 67
}

TMPDIR=$system_temp
export TMPDIR

if [ "$pinned_ref" = '@public' ]; then
  case "/$public_dir/" in
    *[!a-zA-Z0-9_./-]*|*//*|*/./*|*/../*|*/.git/*)
      echo "invalid public skill directory" >&2
      exit 65 ;;
  esac
elif [ "$#" -ne 3 ] || ! git check-ref-format "$pinned_ref" >/dev/null 2>&1; then
  echo "invalid Git reference or unexpected directory" >&2
  exit 65
else
  case "$pinned_ref" in
    refs/heads/?*|refs/tags/?*) ;;
    *) echo "ref must be a full branch or tag reference" >&2; exit 65 ;;
  esac
fi

project_root=$(pwd -P)
current_worktree=$(git rev-parse --show-toplevel 2>/dev/null || :)
script_worktree=$(git -C "$script_dir" rev-parse --show-toplevel 2>/dev/null || :)

if [ -n "$current_worktree" ]; then
  current_worktree=$(resolve_directory "$current_worktree") || {
    echo "unable to resolve the current Git worktree" >&2
    exit 67
  }
fi

if [ -n "$script_worktree" ]; then
  script_worktree=$(resolve_directory "$script_worktree") || {
    echo "unable to resolve the loader Git worktree" >&2
    exit 67
  }
fi

temp_base=$(resolve_directory "$requested_temp") || temp_base=
if path_is_within "$temp_base" "$project_root" || path_is_within "$system_temp" "$project_root"; then
  echo "choose a temporary directory outside the project" >&2
  exit 67
fi
if [ -z "$temp_base" ] || \
  path_is_within "$temp_base" "$current_worktree" || \
  path_is_within "$temp_base" "$script_worktree"; then
  temp_base=$system_temp
fi

if path_is_within "$temp_base" "$current_worktree" || \
  path_is_within "$temp_base" "$script_worktree"; then
  echo "system temporary directory is inside a Git worktree" >&2
  exit 67
fi

TMPDIR=$temp_base
export TMPDIR

checkout_root=$(mktemp -d "$temp_base/ai-prototype-workflow.XXXXXX")

cleanup_on_failure() {
  status=$?
  trap - EXIT HUP INT TERM
  if [ "$status" -ne 0 ]; then
    rm -rf -- "$checkout_root"
  fi
  exit "$status"
}

trap cleanup_on_failure EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

resolved_checkout_root=$(resolve_directory "$checkout_root") || {
  echo "unable to resolve the temporary checkout directory" >&2
  exit 67
}
checkout_root=$resolved_checkout_root

if path_is_within "$checkout_root" "$current_worktree" || \
  path_is_within "$checkout_root" "$script_worktree"; then
  echo "temporary checkout directory is inside a Git worktree" >&2
  exit 67
fi

checkout_path=$checkout_root/source

empty_template=$checkout_root/empty-template
mkdir "$empty_template"

git \
  -c core.hooksPath="$empty_template" \
  -c core.worktree="$checkout_path" \
  init -q --object-format=sha1 --template="$empty_template" "$checkout_path"

disabled_hooks=$checkout_path/.git/disabled-hooks
mkdir "$disabled_hooks"
rmdir "$empty_template"

mkdir "$checkout_path/.git/info"
printf '%s\n' \
  '* -filter -text -eol -ident -working-tree-encoding' \
  > "$checkout_path/.git/info/attributes"

git_in_checkout() {
  git \
    --git-dir="$checkout_path/.git" \
    --work-tree="$checkout_path" \
    -c core.hooksPath="$disabled_hooks" \
    "$@"
}

git_checkout_isolated() {
  GIT_CONFIG_GLOBAL=/dev/null \
  GIT_CONFIG_SYSTEM=/dev/null \
  GIT_CONFIG_NOSYSTEM=1 \
  git \
    --git-dir="$checkout_path/.git" \
    --work-tree="$checkout_path" \
    -c core.hooksPath="$disabled_hooks" \
    -c core.autocrlf=false \
    -c core.eol=lf \
    "$@"
}

actual_worktree=$(git_in_checkout rev-parse --show-toplevel)
actual_worktree=$(resolve_directory "$actual_worktree") || {
  echo "unable to resolve the temporary Git worktree" >&2
  exit 67
}

if [ "$actual_worktree" != "$checkout_path" ]; then
  echo "temporary Git worktree resolved outside the checkout directory" >&2
  exit 67
fi

git_in_checkout remote add origin "$fetch_url"
if [ "$pinned_ref" = '@public' ]; then
  # Public repositories can be large. Materialize only the pinned Skill subtree.
  git_in_checkout config core.sparseCheckout true
  git_in_checkout config core.sparseCheckoutCone false
  printf '/%s/\n' "$public_dir" > "$checkout_path/.git/info/sparse-checkout"
  git_in_checkout fetch -q --no-tags --depth 1 --filter=blob:none -- origin "$expected_commit"
else
  git_in_checkout fetch -q --depth 1 -- origin "$pinned_ref"
fi

actual_commit=$(git_in_checkout rev-parse --verify 'FETCH_HEAD^{commit}')
if [ "$actual_commit" != "$expected_commit" ]; then
  echo "pinned ref resolved to $actual_commit, expected $expected_commit" >&2
  exit 66
fi

git_checkout_isolated checkout -q --detach "$actual_commit"
if [ -n "$public_dir" ]; then
  entry="$checkout_path/$public_dir/SKILL.md"
  mode=$(git_checkout_isolated ls-tree "$actual_commit" -- "$public_dir/SKILL.md")
  case "$mode" in
    "100644 blob "*|"100755 blob "*) ;;
    *) echo "missing or invalid public SKILL.md" >&2; exit 67 ;;
  esac
  if [ ! -f "$entry" ] || [ -L "$entry" ] || [ ! -s "$entry" ]; then
    echo "missing or invalid public SKILL.md" >&2
    exit 67
  fi
fi

trap - EXIT HUP INT TERM
printf '%s\n' "$checkout_path"
