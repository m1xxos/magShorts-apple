# magShorts для iPhone и iPad

Нативный SwiftUI-клиент для собственного сервера magShorts. На iPad приложение открывает библиотеку с папками, источниками и последними публикациями. На iPhone стартовый экран — вертикальная лента Shorts. Вкладки библиотеки, Shorts и сохранённого доступны на обоих устройствах.

## Готовая сборка

### AltStore Classic

На iPhone или iPad откройте **AltStore Classic → Sources → +** и один раз добавьте адрес источника.

```text
https://github.com/m1xxos/magShorts-apple/releases/latest/download/altstore.json
```

Установите **magShorts** из источника. После успешной сборки `main` в AltStore появится новая версия. Нажмите **Update** в **My Apps**, когда захотите её установить. AltStore подписывает приложение вашим Apple Account.

[Последний IPA](https://github.com/m1xxos/magShorts-apple/releases/latest/download/MagShorts.ipa) · [Настройка AltStore Classic на Mac](https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos)

### Артефакты GitHub Actions

В разделе Actions откройте успешный запуск **Build magShorts** и скачайте артефакт **MagShorts**. Распакуйте внешний ZIP. Внутри лежат два файла.

* `MagShorts.ipa` для iPhone и iPad с версией ОС 26 или новее. Пакет подготовлен для подписи вашим Apple Account. При установленном AltStore Classic откройте вкладку **My Apps**, нажмите **+** и выберите IPA из приложения «Файлы». Во время установки AltServer на Mac должен быть доступен. Бесплатную подпись нужно обновлять каждые семь дней.
* `MagShorts-simulator.zip` для Apple Silicon Mac с Xcode и симулятором iOS 26 или новее. Распакуйте архив и перетащите `MagShorts.app` в открытое окно Simulator.

## Запуск из исходников

1. Установите Xcode 26 или новее с поддержкой iOS и откройте `MagShorts.xcodeproj`.
2. Выберите схему **MagShorts** и симулятор с iOS или iPadOS 26 или новее. Нажмите **Run**.
3. Для установки на устройство добавьте Apple Account в настройках Xcode. В **Signing & Capabilities** выберите свою **Personal Team**. Если идентификатор приложения уже занят, укажите собственный Bundle Identifier.
4. Подключите iPhone или iPad, подтвердите доверие к Mac и включите режим разработчика на устройстве, если Xcode попросит. Выберите устройство и нажмите **Run**. Повторите для второго устройства. У бесплатной Personal Team профиль действует семь дней, после чего сборку нужно установить через Xcode снова.
5. При первом запуске введите HTTPS-адрес вашего сервера magShorts, имя пользователя и пароль. Используйте адрес, доступный с самого устройства, с доверенным TLS-сертификатом.

[Установка на свои устройства через Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account/)

## Данные

Сервер предоставляет статьи, список папок и источников, рекомендации, Shorts и сохранённое. Для обложек папок клиент использует массив `preview_images` в ответе `GET /api/folders`. На старом сервере клиент подбирает до трёх разных обложек из последних статей папки. Пустая папка получает системную иконку. Удалённая из ленты сохранённая статья продолжает открываться по оригинальной ссылке.

Приложение использует HTTPS и серверную сессию. Пароль вводится при входе. Для чтения требуется подключение к серверу. Для выхода откройте меню учётной записи в боковой панели библиотеки.

## Проверка сборки

```sh
xcodebuild -project MagShorts.xcodeproj -scheme MagShorts -configuration Debug -destination 'generic/platform=iOS Simulator' build
```
