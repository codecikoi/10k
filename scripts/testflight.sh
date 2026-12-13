#!/bin/bash
# Собирает PHOTOLOX и отправляет сборку в App Store Connect, откуда она попадает в TestFlight.
#
#   scripts/testflight.sh          архив, подпись и выгрузка в App Store Connect
#   scripts/testflight.sh --ipa    только подписанный IPA в build/export, без выгрузки
#
# Подпись автоматическая, команда 82Z8PVTNP5. Нужен один из двух способов входа:
#   - аккаунт команды добавлен в Xcode → Settings → Accounts;
#   - ключ App Store Connect API: переменные ASC_KEY_PATH (путь к .p8),
#     ASC_KEY_ID и ASC_ISSUER_ID.
# Номер сборки — Build в настройках таргета (CURRENT_PROJECT_VERSION в project.pbxproj).
# Это номер следующей выгрузки: 1, 2, 3… После успешной выгрузки скрипт сам поднимает его
# на единицу, изменённый project.pbxproj нужно закоммитить. BUILD_NUMBER задаёт номер вручную.
# При новой версии (MARKETING_VERSION) Build ставят обратно на 1.
set -euo pipefail
cd "$(dirname "$0")/.."

mode=upload
case "${1:-}" in
  "") ;;
  --ipa) mode=export ;;
  *) echo "Неизвестный аргумент: $1" >&2; exit 64 ;;
esac

project_file=PHOTOLOX.xcodeproj/project.pbxproj
project_builds=$(sed -n 's/.*CURRENT_PROJECT_VERSION = \([^;]*\);.*/\1/p' "$project_file" | sort -u)
if [[ ! "$project_builds" =~ ^[0-9]+$ ]]; then
  echo "Build в Debug и Release должен быть одним целым числом, сейчас: $project_builds" >&2
  exit 65
fi
build_number="${BUILD_NUMBER:-$project_builds}"
if [[ ! "$build_number" =~ ^[0-9]+$ ]]; then
  echo "BUILD_NUMBER должен быть целым числом, сейчас: $build_number" >&2
  exit 64
fi
version=$(sed -n 's/.*MARKETING_VERSION = \([^;]*\);.*/\1/p' "$project_file" | sort -u)
archive=build/PHOTOLOX.xcarchive
export_dir=build/export
options=build/ExportOptions.plist

auth=(-allowProvisioningUpdates)
if [[ -n "${ASC_KEY_PATH:-}" ]]; then
  : "${ASC_KEY_ID:?нужен ASC_KEY_ID}" "${ASC_ISSUER_ID:?нужен ASC_ISSUER_ID}"
  auth+=(-authenticationKeyPath "$ASC_KEY_PATH"
         -authenticationKeyID "$ASC_KEY_ID"
         -authenticationKeyIssuerID "$ASC_ISSUER_ID")
fi

rm -rf "$archive" "$export_dir"
mkdir -p build
cp scripts/ExportOptions.plist "$options"
plutil -replace destination -string "$mode" "$options"

echo "Архив PHOTOLOX $version ($build_number)"
xcodebuild archive \
  -project PHOTOLOX.xcodeproj \
  -scheme PHOTOLOX \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$archive" \
  "${auth[@]}" \
  CURRENT_PROJECT_VERSION="$build_number"

xcodebuild -exportArchive \
  -archivePath "$archive" \
  -exportPath "$export_dir" \
  -exportOptionsPlist "$options" \
  "${auth[@]}"

if [[ "$mode" == upload ]]; then
  next=$((build_number + 1))
  sed -i '' "s/CURRENT_PROJECT_VERSION = [^;]*;/CURRENT_PROJECT_VERSION = $next;/" "$project_file"
  echo "Сборка $version ($build_number) выгружена. Через 5–30 минут она появится в App Store Connect → TestFlight."
  echo "Следующая выгрузка получит номер $next. Закоммить $project_file."
else
  echo "IPA лежит в $export_dir. Выгрузить можно через Transporter."
fi
