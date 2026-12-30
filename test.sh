#!/usr/bin/env bash
# 임시 폴더에서 export.sh·import.sh·macos.sh 를 돌려 동작을 확인합니다.
# 실제 홈 폴더와 이 저장소의 config/·Brewfile 은 건드리지 않습니다: 스크립트를 임시 폴더에 복사해 돌리고,
# HOME 은 임시 홈으로, brew·defaults·killall 은 가짜로 바꿉니다(부른 것을 기록만 하고, defaults 는 값을 임시 파일에 둡니다).
# 사용: ./test.sh
set -euo pipefail
repo=$(cd "$(dirname "$0")" && pwd)

if [ "$(uname -s)" != Darwin ]; then
  echo "macOS 에서만 돕니다: $(uname -s)" >&2
  exit 1
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
work="$tmp/work"       # 저장소 대역
home="$tmp/home"       # 홈 폴더 대역
dotfiles="$tmp/dotfiles" # 다른 도구가 관리하는 파일(홈에서는 심볼릭 링크로 가리킵니다)
stubs="$tmp/stubs"
calls="$tmp/calls"

mkdir -p "$work" "$home" "$dotfiles" "$stubs"
cp "$repo/common.sh" "$repo/export.sh" "$repo/import.sh" "$repo/macos.sh" "$work/"
git -C "$work" init -q
cat > "$work/files.txt" <<'MANIFEST'
# 테스트용 목록입니다.
.zshrc
.gitconfig
.ssh/config
.config/app
.missing
MANIFEST

cat > "$stubs/brew" <<'STUB'
#!/usr/bin/env bash
echo "brew $*" >> "$CALLS"
case "${1:-} ${2:-}" in
  "bundle dump")
    # 테스트가 brew 의 실패를 보고 싶을 때 BREW_FAIL 을 채웁니다.
    [ -z "${BREW_FAIL:-}" ] || exit 1
    for arg in "$@"; do
      case "$arg" in
        --file=*)
          echo 'brew "git"' > "${arg#--file=}"
          # 테스트가 Brewfile 에 줄을 더 넣고 싶을 때, 그 줄을 담은 파일을 BREW_EXTRA 로 알려 줍니다.
          [ ! -f "${BREW_EXTRA:-}" ] || cat "$BREW_EXTRA" >> "${arg#--file=}"
          ;;
      esac
    done
    ;;
  "bundle check") echo "The Brewfile's dependencies are satisfied." ;;
esac
STUB
cat > "$stubs/killall" <<'STUB'
#!/usr/bin/env bash
echo "killall $*" >> "$CALLS"
STUB
# 가짜 defaults 는 값을 DEFAULTS_NOW 파일("도메인 키 값" 한 줄씩)에 둡니다.
# 진짜처럼 read 는 없는 키에 실패하고, bool 은 1·0 으로 보여 줍니다.
cat > "$stubs/defaults" <<'STUB'
#!/usr/bin/env bash
echo "defaults $*" >> "$CALLS"
case "${1:-}" in
  read)
    while read -r domain key value; do
      if [ "$domain $key" = "$2 $3" ]; then
        echo "$value"
        exit 0
      fi
    done < "$DEFAULTS_NOW"
    exit 1
    ;;
  write)
    new=$5
    case "$4:$5" in
      -bool:true) new=1 ;;
      -bool:false) new=0 ;;
    esac
    while read -r domain key value; do
      [ "$domain $key" = "$2 $3" ] || echo "$domain $key $value"
    done < "$DEFAULTS_NOW" > "$DEFAULTS_NOW.new"
    echo "$2 $3 $new" >> "$DEFAULTS_NOW.new"
    mv "$DEFAULTS_NOW.new" "$DEFAULTS_NOW"
    ;;
esac
STUB
chmod +x "$stubs"/*
: > "$calls"
defaults_now="$tmp/defaults-now"
: > "$defaults_now"
# 가짜가 진짜보다 먼저 잡히지 않으면 이 Mac 의 설정이 바뀔 수 있으니 돌리지 않습니다.
for name in brew defaults killall; do
  if [ "$(PATH="$stubs:$PATH" command -v "$name")" != "$stubs/$name" ]; then
    echo "가짜 $name 이 잡히지 않아 멈춥니다." >&2
    exit 1
  fi
done

failures=0
status=0
out=""

# 스크립트를 임시 홈에서 돌리고, 종료 코드는 status 에 출력은 out 에 둡니다.
run() {
  local script=$1
  shift
  status=0
  out=$(HOME="$home" PATH="$stubs:$PATH" CALLS="$calls" DEFAULTS_NOW="$defaults_now" "$work/$script" "$@" 2>&1) || status=$?
}

# check <설명> <명령…>: 명령이 성공해야 합니다.
check() {
  local name=$1
  shift
  if "$@"; then
    echo "  ok    $name"
  else
    echo "  FAIL  $name"
    # 원인을 볼 수 있게 마지막으로 돌린 스크립트의 종료 코드와 출력을 붙입니다.
    echo "        종료 코드 $status, 출력:"
    while IFS= read -r line; do echo "        | $line"; done <<< "$out"
    failures=$((failures + 1))
  fi
}

exits() { [ "$status" -eq "$1" ]; }
prints() { grep -qF -- "$1" <<< "$out"; }
prints_line() { grep -qxF -- "$1" <<< "$out"; }
not() { ! "$@"; }
same() { cmp -s "$1" "$2"; }
same_tree() { diff -r "$1" "$2" > /dev/null; }
mode() { [ "$(stat -f %Lp "$2")" = "$1" ]; }
same_mode() { [ "$(stat -f %Lp "$1")" = "$(stat -f %Lp "$2")" ]; }
called() { grep -q "^$1 " "$calls"; }
called_times() { [ "$(grep -c "^$2 " "$calls")" -eq "$1" ]; }
# 지금 홈·config 를 복사해 두고, 나중에 same_tree 로 그대로인지 봅니다.
# 심볼릭 링크는 가리키는 내용을 복사합니다(-L). 링크째 복사하면 링크를 통해 바뀐 내용을 놓칩니다.
keep() { rm -rf "$tmp/kept-$1" && cp -RL "$2" "$tmp/kept-$1"; }

echo "config/ 가 비어 있을 때"
run import.sh
check "import 는 넣을 것이 없다고 알리고 멈춥니다" exits 1
check "export 를 먼저 하라고 안내합니다" prints "./export.sh"

echo "처음 내보내기"
mkdir -p "$home/.ssh" "$home/.config/app/sub"
echo "zsh v1" > "$dotfiles/zshrc"
# HOME 이 임시 홈이라 git 도 이 파일을 읽습니다. 올바른 git 설정이어야 합니다.
printf '[core]\n\teditor = vim\n' > "$dotfiles/gitconfig"
ln -s "$dotfiles/zshrc" "$home/.zshrc"
ln -s "$dotfiles/gitconfig" "$home/.gitconfig"
echo "Host a" > "$home/.ssh/config"
echo '{"a":1}' > "$home/.config/app/a.json"
echo '{"b":1}' > "$home/.config/app/sub/b.json"
# 앱이 자기만 읽게(600) 둔 설정 파일입니다.
chmod 600 "$home/.config/app/sub/b.json"
echo "local" > "$home/.zshrc.local"
touch "$home/.config/app/.DS_Store"
run export.sh
check "export 가 끝납니다" exits 0
check "심볼릭 링크는 가리키는 내용을 담습니다" same "$work/config/.zshrc" "$dotfiles/zshrc"
check "담긴 것은 링크가 아니라 일반 파일입니다" not test -L "$work/config/.zshrc"
check "폴더는 하위 폴더까지 담습니다" same "$work/config/.config/app/sub/b.json" "$home/.config/app/sub/b.json"
check "목록에 없는 파일은 담지 않습니다" not test -e "$work/config/.zshrc.local"
check ".DS_Store 는 담지 않습니다" not test -e "$work/config/.config/app/.DS_Store"
check "없는 파일은 건너뛰고 알립니다" prints "없음(건너뜀): .missing"
check "Brewfile 을 뽑습니다" test -s "$work/Brewfile"
check "경고할 것이 없으면 경고하지 않습니다" not prints "⚠"
run import.sh --dry-run
check "내보낸 직후에는 넣을 차이가 없습니다" prints "차이 없음"

echo "다른 기기의 변경을 받은 상태"
echo "zsh v2" > "$work/config/.zshrc"
echo "Host b" > "$work/config/.ssh/config"
echo '{"new":1}' > "$work/config/.config/app/new.json"
# git 은 실행 권한만 기록하므로, 다른 기기에서 받은 파일은 600 이 아니라 644 로 옵니다.
echo '{"b":2}' > "$work/config/.config/app/sub/b.json"
chmod 644 "$work/config/.config/app/sub/b.json"
rm "$work/config/.gitconfig"
chmod 644 "$home/.ssh/config"
keep config "$work/config"
keep home "$home"
run export.sh
check "넣기 전에는 export 가 멈춥니다" exits 1
check "멈춘 export 는 config/ 를 그대로 둡니다" same_tree "$work/config" "$tmp/kept-config"

echo "잘못 쓴 인자"
run import.sh --dryrun
check "import --dryrun 은 멈춥니다" exits 2
check "멈춘 import 는 홈을 그대로 둡니다" same_tree "$home" "$tmp/kept-home"
run import.sh --dry-run extra
check "import --dry-run extra 는 멈춥니다" exits 2
run import.sh extra
check "import extra 는 멈춥니다" exits 2
check "여전히 홈은 그대로입니다" same_tree "$home" "$tmp/kept-home"
run export.sh --dry-run
check "export --dry-run 은 멈춥니다" exits 2
check "사용법을 알립니다" prints "사용: ./export.sh"
check "멈춘 export 는 config/ 를 그대로 둡니다" same_tree "$work/config" "$tmp/kept-config"

echo "미리 보기"
run import.sh --dry-run
check "import --dry-run 이 끝납니다" exits 0
check "바뀌는 파일을 보여 줍니다" prints "~ .zshrc"
check "새로 넣는 파일을 보여 줍니다" prints "+ .config/app/new.json"
check "지우는 파일을 보여 줍니다" prints "- .gitconfig"
check "같은 파일은 보여 주지 않습니다" not prints ".config/app/a.json"
check "미리 보기는 홈을 그대로 둡니다" same_tree "$home" "$tmp/kept-home"
check "미리 보기는 백업을 만들지 않습니다" not test -e "$work/backup"
run export.sh
check "미리 보기 뒤에도 export 는 멈춥니다" exits 1

echo "넣기"
run import.sh
check "import 가 끝납니다" exits 0
check "바뀐 파일을 넣습니다" same "$home/.zshrc" "$work/config/.zshrc"
check "심볼릭 링크는 링크로 남습니다" test -L "$home/.zshrc"
check "링크가 가리키는 파일의 내용이 바뀝니다" same "$dotfiles/zshrc" "$work/config/.zshrc"
check "새 파일을 넣습니다" same "$home/.config/app/new.json" "$work/config/.config/app/new.json"
check "저장소에 없는 파일은 홈에서 지웁니다" not test -L "$home/.gitconfig"
check "지울 때 링크가 가리키던 파일은 남깁니다" test -f "$dotfiles/gitconfig"
check "ssh 설정은 권한을 600 으로 둡니다" mode 600 "$home/.ssh/config"
check "이미 있던 파일은 내용만 바꿉니다" same "$home/.config/app/sub/b.json" "$work/config/.config/app/sub/b.json"
check "이미 있던 파일의 권한은 그대로 둡니다" mode 600 "$home/.config/app/sub/b.json"
check "새로 넣는 파일은 저장소 파일의 권한을 따릅니다" same_mode "$home/.config/app/new.json" "$work/config/.config/app/new.json"
check "목록에 없는 파일은 건드리지 않습니다" same "$home/.zshrc.local" "$tmp/kept-home/.zshrc.local"
check "임시 파일을 남기지 않습니다" not test -e "$home/.ssh/config.tmp"
backup=$(find "$work/backup" -mindepth 1 -maxdepth 1 -type d 2> /dev/null | head -1 || true)
check "덮인 파일을 백업합니다" grep -qx "zsh v1" "$backup/.zshrc"
check "지운 파일을 백업합니다" same "$backup/.gitconfig" "$dotfiles/gitconfig"
check "바뀌지 않은 파일은 백업하지 않습니다" not test -e "$backup/.config/app/a.json"
run import.sh
check "다시 넣으면 차이가 없습니다" prints "차이 없음"

echo "넣은 뒤 내보내기"
run export.sh
check "넣은 뒤에는 export 가 됩니다" exits 0
check "왕복해도 config/ 가 그대로입니다" same_tree "$work/config" "$tmp/kept-config"
echo "zsh v3" > "$dotfiles/zshrc"
rm "$home/.config/app/a.json"
run export.sh
check "홈에서 바꾼 내용을 담습니다" grep -qx "zsh v3" "$work/config/.zshrc"
check "홈에서 지운 파일은 config/ 에서도 빠집니다" not test -e "$work/config/.config/app/a.json"

echo "내보내다 실패할 때"
echo "zsh v3.1" > "$dotfiles/zshrc"
chmod 000 "$home/.config/app/sub/b.json"
keep config "$work/config"
run export.sh
check "읽을 수 없는 파일이 있으면 export 는 멈춥니다" exits 1
check "어느 설정인지 알립니다" prints "내보내지 못해 멈춥니다: .config/app"
check "멈춘 export 는 config/ 를 그대로 둡니다" same_tree "$work/config" "$tmp/kept-config"
check "담다 만 것을 남기지 않습니다" not test -e "$work/.git/mac-setting-export"
chmod 600 "$home/.config/app/sub/b.json"
export BREW_FAIL=1
run export.sh
unset BREW_FAIL
check "brew 가 실패해도 export 는 멈춥니다" exits 1
check "이때도 config/ 를 그대로 둡니다" same_tree "$work/config" "$tmp/kept-config"
run export.sh
check "원인을 없애면 import 없이 바로 export 가 됩니다" exits 0
check "그때 바뀐 내용을 담습니다" grep -qx "zsh v3.1" "$work/config/.zshrc"

echo "올리면 안 되는 흔적"
echo "api_key = abc" >> "$dotfiles/zshrc"
run export.sh
check "키처럼 보이는 줄을 경고합니다" prints "⚠"
check "어느 줄인지 보여 줍니다" prints "config/.zshrc:"
check "금지어 목록이 없으면 금지어 경고가 없습니다" not prints "금지어"
# 이 기기에만 두는 금지어 목록입니다. 주석·빈 줄·앞뒤 공백이 섞여 있어도 됩니다.
words="$work/.git/mac-setting-private-words"
printf '%s\n' "# 회사 이름" "" "   " > "$words"
run export.sh
check "주석과 빈 줄뿐인 목록은 아무 줄도 잡지 않습니다" not prints "금지어"
printf '%s\n' "# 회사 이름" "" "  Example Corp  " "pj.nebula" > "$words"
echo "export WORK_HOST=git.EXAMPLE corp.test" >> "$dotfiles/zshrc"
echo "alias pj='cd ~/src/pjXnebula'" >> "$dotfiles/zshrc"
run export.sh
check "금지어가 든 줄을 경고합니다" prints "금지어"
check "대소문자가 달라도 찾습니다" prints "export WORK_HOST=git.EXAMPLE corp.test"
check "적힌 글자 그대로만 찾습니다(. 은 아무 글자가 아닙니다)" not prints "pjXnebula"
check "목록이 어디 있는지 알립니다" prints "$words"
check "막지는 않습니다" exits 0
export BREW_EXTRA="$tmp/brew-extra"
echo 'cask "example-corp-vpn"' > "$BREW_EXTRA"
printf '%s\n' "example-corp" > "$words"
run export.sh
rm "$BREW_EXTRA"
check "Brewfile 에서도 찾습니다" prints 'Brewfile:2:cask "example-corp-vpn"'
rm "$words"
run export.sh
check "목록을 지우면 금지어 경고가 없습니다" not prints "금지어"

echo "git 이 저장소를 읽지 못할 때"
echo "zsh v4" > "$work/config/.zshrc"
keep config "$work/config"
keep home "$home"
mv "$work/.git" "$work/.git-off"
run export.sh
check ".git 이 없으면 export 는 멈춥니다" exits 1
check "이유를 알립니다" prints "git 이 이 저장소를 읽지 못해 멈춥니다"
check "넣으라는 틀린 안내를 하지 않습니다" not prints "./import.sh"
check "멈춘 export 는 config/ 를 그대로 둡니다" same_tree "$work/config" "$tmp/kept-config"
run import.sh
check ".git 이 없으면 import 는 멈춥니다" exits 1
check "이유를 알립니다" prints "git 이 이 저장소를 읽지 못해 멈춥니다"
check "멈춘 import 는 홈을 그대로 둡니다" same_tree "$home" "$tmp/kept-home"
run import.sh --dry-run
check "미리 보기는 .git 이 없어도 됩니다" exits 0
check "미리 보기에 차이가 나옵니다" prints "~ .zshrc"
mv "$work/.git-off" "$work/.git"
echo "git 이 읽을 수 없는 줄" > "$home/.gitconfig"
keep home "$home"
run import.sh
check "git 설정을 읽을 수 없으면 import 는 멈춥니다" exits 1
check "git 이 한 말을 그대로 보여 줍니다" prints "bad config line"
check "멈춘 import 는 홈을 그대로 둡니다" same_tree "$home" "$tmp/kept-home"
run export.sh
check "git 설정을 읽을 수 없으면 export 는 멈춥니다" exits 1
check "멈춘 export 는 config/ 를 그대로 둡니다" same_tree "$work/config" "$tmp/kept-config"
rm "$home/.gitconfig"
# 넣는 설정이 git 을 못 쓰게 만들어도, 넣은 것은 끝까지 넣고 맞춘 표시를 남깁니다.
echo "git 이 읽을 수 없는 줄" > "$work/config/.gitconfig"
rm -f "$work/.git/mac-setting-sync"
run import.sh
check "읽을 수 없는 git 설정을 넣는 import 도 끝납니다" exits 0
check "끝까지 넣습니다" same "$home/.gitconfig" "$work/config/.gitconfig"
check "맞춘 표시를 남깁니다" test -s "$work/.git/mac-setting-sync"
check "완료를 알립니다" prints "완료."

echo "macos.sh"
settings=$(grep -c '^set_default ' "$work/macos.sh" || true)
: > "$calls"
run macos.sh --dry-run
check "--dry-run 이 끝납니다" exits 0
check "값이 없는 설정은 적용할 명령을 지금 값 없음과 함께 보여 줍니다" prints "defaults write NSGlobalDomain KeyRepeat -int 2   (지금: 없음)"
check "바뀔 항목 수를 알립니다(설정 전부와 폴더 하나)" prints "바뀔 항목 $((settings + 1))개 · 이미 같은 설정 0개"
check "--dry-run 은 지금 값을 읽습니다" called "defaults read"
check "--dry-run 은 값을 쓰지 않습니다" not called "defaults write"
check "--dry-run 은 Dock·Finder 를 다시 띄우지 않습니다" not called killall
check "--dry-run 은 폴더를 만들지 않습니다" not test -e "$home/Screenshots"

cat > "$defaults_now" <<'NOW'
NSGlobalDomain KeyRepeat 2
NSGlobalDomain InitialKeyRepeat 25
NSGlobalDomain ApplePressAndHoldEnabled 0
com.apple.AppleMultitouchTrackpad Clicking 0
com.apple.dock autohide 1
com.apple.dock show-recents 0
NOW
: > "$calls"
run macos.sh --dry-run
check "값이 다른 설정은 지금 값과 함께 보여 줍니다" prints "defaults write NSGlobalDomain InitialKeyRepeat -int 15   (지금: 25)"
check "bool 은 1·0 으로 읽은 값과 비교합니다" prints "defaults write com.apple.AppleMultitouchTrackpad Clicking -bool true   (지금: 0)"
check "이미 같은 숫자 설정은 보여 주지 않습니다" not prints "NSGlobalDomain KeyRepeat"
check "이미 같은 bool 설정은 보여 주지 않습니다" not prints "ApplePressAndHoldEnabled"
check "바뀔 것이 있는 구획은 제목을 보여 줍니다" prints_line "키보드"
check "바뀔 것이 없는 구획은 제목도 보여 주지 않습니다" not prints_line "Dock"
check "같은 설정 수를 알립니다" prints "바뀔 항목 $((settings + 1 - 4))개 · 이미 같은 설정 4개"
check "값이 일부 같아도 --dry-run 은 값을 쓰지 않습니다" not called "defaults write"

: > "$calls"
run macos.sh
check "적용이 끝납니다" exits 0
check "적용은 이미 같은 값도 빼지 않고 모두 씁니다" called_times "$settings" "defaults write"
check "적용은 지금 값을 읽지 않습니다" not called "defaults read"
check "적용은 Dock·Finder 를 다시 띄웁니다" called killall
check "적용은 스크린샷 폴더를 만듭니다" test -d "$home/Screenshots"
check "로그아웃 안내를 보여 줍니다" prints "로그아웃"

: > "$calls"
run macos.sh --dry-run
check "적용한 뒤의 --dry-run 이 끝납니다" exits 0
check "적용한 뒤에는 바뀔 설정이 없다고 알립니다" prints "바뀔 설정이 없습니다(이미 같은 설정 ${settings}개)"
check "바뀔 설정이 없으면 명령을 보여 주지 않습니다" not prints "defaults write"
check "바뀔 설정이 없으면 Dock·Finder 를 다시 띄운다고 하지 않습니다" not prints "killall"
check "바뀔 설정이 없는 --dry-run 도 값을 쓰지 않습니다" not called "defaults write"

: > "$calls"
run macos.sh --dryrun
check "--dryrun 은 멈춥니다" exits 2
run macos.sh --dry-run extra
check "--dry-run extra 는 멈춥니다" exits 2
check "멈춘 macos.sh 는 아무것도 적용하지 않습니다" not test -s "$calls"

echo
if [ "$failures" -gt 0 ]; then
  echo "실패 $failures 건"
  exit 1
fi
echo "모두 통과"
