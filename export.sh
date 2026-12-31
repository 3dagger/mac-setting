#!/usr/bin/env bash
# 이 Mac 의 설정 중 files.txt 에 적힌 것만 config/ 로 내보내고, Homebrew 설치 목록을 Brewfile 로 뽑습니다.
# 사용: ./export.sh
set -euo pipefail
cd "$(dirname "$0")"
source ./common.sh
require_macos

# 옵션이 없습니다. --dry-run 등을 붙이면 무시하고 내보내 버리지 않고 멈춥니다.
if [ $# -gt 0 ]; then
  echo "알 수 없는 인자입니다: $*" >&2
  echo "사용: ./export.sh   (옵션이 없습니다. 내보낸 결과는 git diff 로 봅니다)" >&2
  exit 2
fi

find_sync_mark

# 이 기기에 아직 넣지 않은 변경(다른 기기에서 받은 것)이 config/ 에 있으면, 내보내기가 그것을 되돌립니다.
# config/ 가 비어 있으면(처음 만드는 저장소) 되돌릴 것이 없으니 그냥 내보냅니다.
if [ -n "$(config_files)" ] && [ "$(cat "$SYNC_MARK" 2> /dev/null)" != "$(config_digest)" ]; then
  echo "config/ 가 이 기기에서 마지막으로 맞춘 뒤 바뀌었습니다(다른 기기의 변경을 받았거나 이 기기에서 처음 씁니다)." >&2
  echo "./import.sh --dry-run 으로 차이를 보고 ./import.sh 로 넣은 뒤 내보내세요." >&2
  exit 1
fi

echo "내보내는 곳: $HOME"

# 지운 설정도 반영되도록 매번 새로 담습니다. 심볼릭 링크는 가리키는 내용을 담습니다.
# .git 안에 다 담은 뒤 config/ 와 바꿉니다. config/ 에 바로 담으면, 읽을 수 없는 파일을 만나 멈췄을 때 일부만 남고
# 그 상태로 import 하면 빠진 파일을 홈에서 지웁니다.
new="$(dirname "$SYNC_MARK")/mac-setting-export"
trap 'rm -rf "$new"' EXIT
rm -rf "$new"
mkdir "$new"
while IFS= read -r path; do
  if [ ! -e "$HOME/$path" ]; then
    echo "  없음(건너뜀): $path"
    continue
  fi
  mkdir -p "$new/$(dirname "$path")"
  if ! cp -RL "$HOME/$path" "$new/$path"; then
    echo "내보내지 못해 멈춥니다: $path" >&2
    echo "config/ 는 바꾸지 않았습니다. 위의 원인을 고친 뒤 다시 돌리세요." >&2
    exit 1
  fi
done < <(manifest)
find "$new" -name .DS_Store -delete

if command -v brew > /dev/null; then
  brew bundle dump --force --file=Brewfile
  echo "Brewfile: $(grep -cE '^(brew|cask|mas|tap|vscode) ' Brewfile) 줄"
else
  echo "  Homebrew 가 없어 Brewfile 을 건너뜁니다."
fi

rm -rf config
mv "$new" config
mark_synced

if found=$(scan_secrets); then
  echo
  echo "⚠ 공개 저장소에 올리면 안 될 수 있는 줄입니다. 커밋 전에 확인하세요:"
  # shellcheck disable=SC2001 # 여러 줄의 줄머리마다 들여쓰기를 넣으므로 ${변수//} 보다 sed 가 맞습니다
  echo "$found" | sed 's/^/  /'
fi

if found=$(scan_private_words); then
  echo
  echo "⚠ 이 기기의 금지어($PRIVATE_WORDS)가 든 줄입니다. 공개 저장소에 올리지 마세요:"
  # shellcheck disable=SC2001 # 위와 같습니다
  echo "$found" | sed 's/^/  /'
fi

echo "완료. git status·git diff 로 바뀐 것을 확인한 뒤 커밋하세요."
