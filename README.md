# PocketSpan

Передаёт текст между Pixel и Mac напрямую по локальной сети. Устройство связи описано в [PROTOCOL.md](docs/PROTOCOL.md).

Сейчас готово: сопряжение по QR-коду и простой текст в обе стороны. Защиты паролей в буфере ещё нет.

## Сборка

Нужны Command Line Tools (Xcode не нужен), JDK 17 и Android SDK (platform 37.1, build-tools 36.0.0).

    mac/build.sh                                  # mac/dist/PocketSpan.app
    cd android && ./gradlew :app:installDebug     # установить на подключённый телефон

## Тесты

    cd mac && swift test && swift build --product pocketspan-testserver
    cd ../android && POCKETSPAN_TESTSERVER=$PWD/../mac/.build/debug/pocketspan-testserver ./gradlew :app:testDebugUnitTest

Второй набор соединяет настоящий код телефона с настоящим кодом Mac. Без `POCKETSPAN_TESTSERVER` сетевые тесты пропускаются.
