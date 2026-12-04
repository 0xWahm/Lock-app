# Smart Lock app (Flutter + MQTT)

See the main [README](../README.md) for setup. Short version:

    cp lib/secrets.example.dart lib/secrets.dart    # then fill it in
    flutter create . --platforms=android            # once
    flutter pub get
    flutter run

Launcher icon: put `icon.png` and `icon_foreground.png` in `assets/icon/`, then `dart run flutter_launcher_icons`.
