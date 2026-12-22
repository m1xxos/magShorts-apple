<h1>
  <img src="MagShorts/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="" width="36" align="top">
  magShorts для iPhone и iPad
</h1>

Листай статьи по одной в Shorts, собирай любимые издания в папки и читай в своём темпе. Это нативный SwiftUI-клиент для твоего сервера [magShorts](https://github.com/m1xxos/magShorts).

[Установить на iPhone или iPad](#установка) · [Скачать IPA](https://github.com/m1xxos/magShorts-apple/releases/latest/download/MagShorts.ipa) · [Репозиторий сервера](https://github.com/m1xxos/magShorts)

## Как выглядит

<p align="center">
  <a href="docs/previews/shorts-screen.webp"><img src="docs/previews/shorts.webp" width="48%" alt="Shorts на iPhone. Статья об Альпах поверх обложки с горным озером."></a>
  <a href="docs/previews/reader-screen.webp"><img src="docs/previews/reader.webp" width="48%" alt="Читалка на iPhone. Заголовок, текст статьи и кнопки оглавления, оформления и сохранения."></a>
</p>
<p align="center">
  <a href="docs/previews/library-screen.webp"><img src="docs/previews/library.webp" width="98%" alt="Библиотека на iPad. Боковая панель с источниками, папки со стопками обложек и сетка свежих статей."></a>
</p>

Нажми на превью, чтобы открыть скриншот целиком. Экраны сняты на симуляторах с демонстрационным набором статей. [Фотографии Unsplash](https://unsplash.com/license)

## Что внутри

- **Shorts.** Один пост на экран. Следующие две обложки загружаются заранее. Свайп вправо сохраняет статью, свайп вниз в начале ленты обновляет подборку.
- **Библиотека.** Папки со стопками обложек, список подписок, поиск и несколько вариантов раскладки. На iPad папки и источники доступны в боковой панели.
- **Читалка.** Настраиваемый шрифт, оглавление и сохранение позиции. Выдели цитату, чтобы сохранить её или добавить заметку.
- **Чтение и подписки.** Статистика времени чтения, дайджест, рекомендации и управление источниками. Интерфейс на английском и русском.

## Установка

Нужен iPhone или iPad с версией ОС 26 или новее и доступ к своему серверу magShorts. При первом запуске введи HTTPS-адрес сервера, имя пользователя и пароль. [Как поднять сервер](https://github.com/m1xxos/magShorts#running-it)

### AltStore Classic

Один раз добавь адрес в **AltStore Classic → Sources → +**.

```text
https://github.com/m1xxos/magShorts-apple/releases/latest/download/altstore.json
```

Установи magShorts из источника. Новые сборки появляются в **My Apps → Update** после публикации из `main`. AltStore подписывает приложение твоим Apple Account. [Установка AltStore Classic](https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos)

### Симулятор

Открой успешный запуск **Build magShorts**, скачай артефакт **MagShorts** и распакуй `MagShorts-simulator.zip`. Перетащи `MagShorts.app` в запущенный симулятор iOS или iPadOS 26 или новее. [Сборки GitHub Actions](https://github.com/m1xxos/magShorts-apple/actions/workflows/build.yml)

### Xcode

Открой `MagShorts.xcodeproj` в Xcode 26 или новее и запусти схему **MagShorts**. Для установки на устройство выбери **Personal Team** в **Signing & Capabilities**. [Подпись с Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account/)

```sh
xcodebuild -project MagShorts.xcodeproj -scheme MagShorts -configuration Debug -destination 'generic/platform=iOS Simulator' build
```
