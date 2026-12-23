# export.sh·import.sh 가 함께 씁니다.

require_macos() {
  if [ "$(uname -s)" != Darwin ]; then
    echo "macOS 에서만 씁니다: $(uname -s)" >&2
    return 1
  fi
}

manifest() {
  grep -v -e '^#' -e '^[[:space:]]*$' files.txt
}

# 이 기기와 마지막으로 맞춘(import·export) config/ 의 지문을 .git 안에 둡니다. 기기마다 따로이고 커밋되지 않습니다.
# 둘 곳을 SYNC_MARK 에 정합니다. git 이 저장소를 읽지 못하면(.git 없이 받은 폴더, 읽을 수 없는 ~/.gitconfig) 둘 곳이 없으니,
# 무엇이든 바꾸기 전에 불러 여기서 멈춥니다. 한 번만 부릅니다 — import 가 ~/.gitconfig 를 바꾼 뒤에는 git 이 실패할 수 있습니다.
find_sync_mark() {
  local dir
  if ! dir=$(git rev-parse --absolute-git-dir 2>&1); then
    echo "git 이 이 저장소를 읽지 못해 멈춥니다. 아무것도 바꾸지 않았습니다." >&2
    echo "  $dir" >&2
    echo "git clone 으로 받은 폴더인지, git 설정이 올바른지(git config --global --list) 확인하세요." >&2
    return 1
  fi
  SYNC_MARK="$dir/mac-setting-sync"
  PRIVATE_WORDS="$dir/mac-setting-private-words"
}

config_files() {
  [ -d config ] || return 0
  (cd config && find . -type f ! -name .DS_Store | sed 's|^\./||' | LC_ALL=C sort)
}

config_digest() {
  config_files | while IFS= read -r f; do shasum "config/$f"; done | shasum | cut -d ' ' -f 1
}

mark_synced() {
  config_digest > "$SYNC_MARK"
}

# 공개 저장소에 올리면 안 되는 흔적을 찾습니다. 맞는 줄을 출력하고, 있으면 0 을 돌려줍니다.
scan_secrets() {
  local targets=()
  [ -d config ] && targets+=(config)
  [ -f Brewfile ] && targets+=(Brewfile)
  [ ${#targets[@]} -gt 0 ] || return 1
  grep -rnEi \
    -e '(token|secret|password|passwd|api[_-]?key)[[:space:]]*[=:]' \
    -e 'email[[:space:]]*=' \
    -e '/Users/' \
    -e '-----BEGIN' \
    -e 'gh[pousr]_[A-Za-z0-9]{20,}' \
    -e 'AKIA[0-9A-Z]{16}' \
    "${targets[@]}"
}

# 이 기기에만 두는 금지어 목록(PRIVATE_WORDS)입니다. .git 안이라 커밋되지 않습니다.
# 회사·사내 프로젝트 이름처럼, 공개 저장소의 검사 규칙에는 적을 수 없는 말을 한 줄에 하나씩 적습니다.
# # 으로 시작하는 줄과 빈 줄은 건너뛰고, 앞뒤 공백은 뗍니다.
private_words() {
  [ -f "$PRIVATE_WORDS" ] || return 0
  sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$PRIVATE_WORDS" | grep -v -e '^#' -e '^$' || true
}

# 금지어가 든 줄을 찾습니다. 적힌 글자 그대로, 대소문자는 가리지 않습니다. 맞는 줄을 출력하고, 있으면 0 을 돌려줍니다.
scan_private_words() {
  local words targets=()
  words=$(private_words)
  [ -n "$words" ] || return 1
  [ -d config ] && targets+=(config)
  [ -f Brewfile ] && targets+=(Brewfile)
  [ ${#targets[@]} -gt 0 ] || return 1
  grep -rnFi -e "$words" "${targets[@]}"
}
