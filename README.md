# PocketSpan

Общий буфер обмена между телефоном Android и Mac, напрямую по локальной сети, без облака и аккаунтов.

Сейчас готово: сопряжение по QR-коду и общий буфер обмена, текст и картинки. С Mac на телефон он работает сам. Картинки можно копировать и файлами в Finder. С телефона на Mac — кнопкой, через «Поделиться» (картинки) или сам, если включить «Расширенный буфер» (нужна отладка по Wi-Fi). Защиты паролей ещё нет, не копируйте их, пока буфер включён.

## Документы

- [Протокол](docs/PROTOCOL.md)
- [Как всё устроено](docs/ARCHITECTURE.md)
- [Как добавить функцию](docs/ADDING_MODULE.md)
- [Проба чтения буфера через adb](docs/clipboard-helper-probe.md)
- [История изменений](CHANGELOG.md)

## Сборка

Нужны Command Line Tools (Xcode не нужен), JDK 17 и Android SDK (platform 37.1, build-tools 36.0.0).

    mac/build.sh                                  # mac/dist/PocketSpan.app
    cd android && ./gradlew :app:installDebug     # установить на подключённый телефон

## Тесты

    cd mac && swift test && swift build --product pocketspan-testserver
    cd ../android && POCKETSPAN_TESTSERVER=$PWD/../mac/.build/debug/pocketspan-testserver ./gradlew :core:test

Вторая команда соединяет настоящий код телефона с настоящим кодом Mac. Без `POCKETSPAN_TESTSERVER` эти тесты пропускаются.
