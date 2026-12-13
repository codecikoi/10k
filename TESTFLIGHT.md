# PHOTOLOX в TestFlight

## Что уже настроено в проекте

- Название на экране телефона: «PHOTOLOX». Иконка сделана из логотипа: 1024×1024, без прозрачности,
  как требует App Store. Логотип стоит и на стартовом экране.
- Bundle ID `com.codecikoi.tenk`, команда `82Z8PVTNP5` (Zoir Ibragimov), подпись автоматическая.
- Версия 1.0.1, сборки нумеруются 1, 2, 3… (у 1.0.0 остались две сборки с длинными номерами
  из времени, 1797175061 и 1797175439).
- `ITSAppUsesNonExemptEncryption = NO`: вопрос про шифрование при каждой сборке не появится.
- Есть оба описания доступа к галерее и `PrivacyInfo.xcprivacy`: приложение ничего не собирает
  и не отслеживает.
- Только iPhone, только портрет, iOS 17+.

Проект `PHOTOLOX.xcodeproj`, таргет и схема `PHOTOLOX`, приложение собирается в `PHOTOLOX.app`.
Bundle ID `com.codecikoi.tenk` остался со времён имени 10K: после создания записи в App Store
Connect его не поменять, а пользователю он не виден.

## 1. Один раз: завести приложение в App Store Connect

1. developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → «+» → App IDs → App.
   Explicit Bundle ID `com.codecikoi.tenk`, описание «PHOTOLOX». Дополнительные возможности не нужны.
2. appstoreconnect.apple.com → Apps → «+» → New App:
   - Platform: iOS.
   - Name: PHOTOLOX. Имя в App Store должно быть уникальным во всём магазине. Поменять его
     можно позже: App Store Connect → App Information → Name.
   - Primary Language: Russian.
   - Bundle ID: `com.codecikoi.tenk`.
   - SKU: любое, например `tenk`.
3. Если App Store Connect просит принять новое соглашение (Agreements), принять его. Без этого
   выгрузка не проходит.

## 2. Выгрузить сборку

Сначала Xcode → Settings → Accounts: там должен быть Apple ID команды Zoir Ibragimov.

Скриптом из корня репозитория:

```bash
scripts/testflight.sh
```

Скрипт собирает архив, подписывает его для App Store и отправляет в App Store Connect. Сертификат
распространения Xcode создаёт сам. Номер сборки берётся из Build в настройках таргета
(`CURRENT_PROJECT_VERSION`): это номер следующей выгрузки. После успешной выгрузки скрипт
поднимает его на единицу. Изменённый `project.pbxproj` нужно закоммитить, иначе на другом
компьютере номер начнётся с прежнего. `scripts/testflight.sh --ipa` только собирает подписанный
IPA в `build/export`, без выгрузки, и номер не трогает.

Без аккаунта в Xcode подойдёт ключ App Store Connect API (Users and Access → Integrations):

```bash
ASC_KEY_PATH=~/keys/AuthKey_XXXX.p8 ASC_KEY_ID=XXXX ASC_ISSUER_ID=xxxxxxxx-... scripts/testflight.sh
```

То же через Xcode: Product → Archive → Distribute App → App Store Connect → Upload. В этом случае
сборка уходит с текущим Build, а после выгрузки его нужно поднять на единицу вручную.

После выгрузки сборка 5–30 минут обрабатывается, потом появляется во вкладке TestFlight.

## 3. Дать сборку другу

Другу нужно приложение TestFlight из App Store. Sideloadly и переподпись раз в 7 дней больше
не нужны, сборка в TestFlight живёт 90 дней.

- Внутреннее тестирование, без проверки Apple: друга добавляют в Users and Access по его
  Apple ID с любой ролью, потом в TestFlight → Internal Testing создают группу и добавляют его.
  Сборки приходят сразу после обработки.
- Внешнее тестирование, по email или публичной ссылке: первую сборку проверяет Beta App Review,
  обычно до суток. Перед этим заполнить TestFlight → Test Information (тексты ниже).

## Тексты для Test Information

Beta App Description:

> PHOTOLOX — фоторедактор, который правит цвет фона отдельно от человека. Человек на фото выделяется
> автоматически. Свет, цвет и HSL по 8 оттенкам можно настраивать для всего кадра, только для
> человека или только для фона. Всё считается на телефоне, без интернета и регистрации.

What to Test:

> Открыть портрет на фоне зелени, выбрать зону «Фон», в HSL поставить зелёный на −100. Листва
> должна стать серой, а одежда и кожа человека остаться прежними. Проверить край маски на волосах
> и сохранение в галерею.

Beta App Review Information: вход в аккаунт не нужен (Sign-in required выключить), контакт —
свои имя, телефон и email. Feedback Email — свой email.

## Следующие сборки

- Та же версия, новая сборка: снова `scripts/testflight.sh`, номер вырастет сам.
- Новая версия, например 1.1.0: поменять Version (`MARKETING_VERSION`) в настройках таргета
  и поставить Build обратно на 1. Номера сборок уникальны только внутри одной версии.

## Частые ошибки

- «No Accounts» или «No signing certificate»: в Xcode не добавлен аккаунт команды (шаг 2).
- «No suitable application records were found»: приложение в App Store Connect не заведено
  или у него другой Bundle ID (шаг 1).
- «The bundle version must be higher»: сборка с таким номером у этой версии уже есть. Поднять
  Build в настройках таргета выше последнего загруженного (видно в TestFlight) и запустить снова.
