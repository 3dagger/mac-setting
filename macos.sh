#!/usr/bin/env bash
# macOS 시스템 설정입니다. 파일을 복사하지 않고 defaults 명령으로 넣습니다
# (~/Library/Preferences 의 plist 는 cfprefsd 가 캐시하고 있어 파일을 덮어써도 돌아갑니다).
# 몇 번 돌려도 결과가 같습니다. 손으로 관리하며, export.sh 가 만들지 않습니다.
# 사용: ./macos.sh [--dry-run]   (--dry-run: 바꾸지 않고, 값이 바뀔 설정만 지금 값과 함께 보여 줍니다)
# 지금 값 보기: defaults read <도메인> <키>   예) defaults read NSGlobalDomain KeyRepeat
set -euo pipefail

# 옵션을 잘못 쓰면(--dryrun 등) 실제로 적용해 버리지 않고 멈춥니다.
dry_run=false
case "$#:${1:-}" in
  0:) ;;
  1:--dry-run) dry_run=true ;;
  *)
    echo "알 수 없는 인자입니다: $*" >&2
    echo "사용: ./macos.sh [--dry-run]" >&2
    exit 2
    ;;
esac

section=""
changed=0
same=0

heading() { section=$1; }

# 구획 제목은 그 구획에서 처음 보여 줄 줄 앞에 한 번만 찍습니다(보여 줄 줄이 없는 구획은 제목도 없습니다).
show() {
  if [ -n "$section" ]; then
    echo "$section"
    section=""
  fi
  echo "  $*"
}

run() {
  show "$*"
  $dry_run || "$@"
}

# set_default <도메인> <키> <-int|-bool|-string> <값>
# --dry-run 에서는 지금 값을 읽어(defaults read), 값이 바뀔 설정만 지금 값과 함께 보여 줍니다.
set_default() {
  local domain=$1 key=$2 type=$3 value=$4
  if ! $dry_run; then
    run defaults write "$domain" "$key" "$type" "$value"
    return
  fi
  local want=$value now
  # defaults read 는 bool 을 1·0 으로 보여 줍니다.
  case "$type:$value" in
    -bool:true) want=1 ;;
    -bool:false) want=0 ;;
  esac
  if now=$(defaults read "$domain" "$key" 2> /dev/null); then
    if [ "$now" = "$want" ]; then
      same=$((same + 1))
      return
    fi
  else
    now="없음"
  fi
  changed=$((changed + 1))
  show "defaults write $domain $key $type $value   (지금: $now)"
}

heading "키보드"
set_default NSGlobalDomain KeyRepeat -int 2                        # 키 반복 속도(작을수록 빠름, UI 최소 2)
set_default NSGlobalDomain InitialKeyRepeat -int 15                # 반복 시작까지(작을수록 짧음, UI 최소 15)
set_default NSGlobalDomain ApplePressAndHoldEnabled -bool false    # 길게 눌러도 악센트 창 대신 반복
set_default NSGlobalDomain NSAutomaticQuoteSubstitutionEnabled -bool false   # 따옴표 자동 변환 끔(코드 붙여넣기)
set_default NSGlobalDomain NSAutomaticDashSubstitutionEnabled -bool false    # 대시 자동 변환 끔
set_default NSGlobalDomain NSAutomaticPeriodSubstitutionEnabled -bool false  # 스페이스 두 번 → 마침표 끔
set_default NSGlobalDomain NSAutomaticSpellingCorrectionEnabled -bool false  # 자동 교정 끔

heading "트랙패드"
set_default com.apple.AppleMultitouchTrackpad Clicking -bool true                    # 탭해서 클릭
set_default com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking -bool true

heading "Finder"
set_default NSGlobalDomain AppleShowAllExtensions -bool true               # 확장자 항상 표시
set_default com.apple.finder ShowPathbar -bool true                        # 경로 막대
set_default com.apple.finder ShowStatusBar -bool true                      # 상태 막대
set_default com.apple.finder FXEnableExtensionChangeWarning -bool false    # 확장자 바꿀 때 확인 창 끔
set_default com.apple.finder FXDefaultSearchScope -string SCcf             # 검색 범위: 지금 폴더
set_default com.apple.desktopservices DSDontWriteNetworkStores -bool true  # 네트워크 드라이브에 .DS_Store 안 만듦

heading "Dock"
set_default com.apple.dock autohide -bool true        # 자동 숨김
set_default com.apple.dock show-recents -bool false   # 최근 앱 영역 끔

heading "스크린샷"
if [ ! -d "$HOME/Screenshots" ]; then
  changed=$((changed + 1))
  run mkdir -p "$HOME/Screenshots"
fi
set_default com.apple.screencapture location -string "$HOME/Screenshots"   # 바탕화면 대신 ~/Screenshots
set_default com.apple.screencapture type -string png

if $dry_run && [ "$changed" -eq 0 ]; then
  echo "바뀔 설정이 없습니다(이미 같은 설정 ${same}개). 돌릴 필요가 없습니다."
  exit 0
fi

heading "적용"
run killall Dock Finder SystemUIServer
if $dry_run; then
  echo "바뀔 항목 ${changed}개 · 이미 같은 설정 ${same}개 — 적용: ./macos.sh"
else
  echo "키보드·트랙패드 설정은 로그아웃하면 모두 반영됩니다."
fi
