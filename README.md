# Smart Door Lock

An ESP32 smart door lock with RFID, keypad and a Flutter app. The app and the lock talk through an MQTT broker (EMQX Cloud, TLS). The repo also contains a fake-ESP32 simulator and the wiring guide for a wooden laser-cut mock-up.

## Features
- Unlock with an RFID card, a master PIN, a temporary guest code (set from the app), or remotely from the app
- Activity log with method and result of every attempt
- Lockout for 30 s after 3 wrong attempts, with an alert in the app
- Auto-relock after 10 s
- "Lock offline" detection in the app (MQTT Last Will)

## Preview
<img src="docs/project.jpg" alt="Smart Door Lock" width="500" height="400">

## Hardware
ESP32 DevKit (WROOM-32), RC522 RFID reader, 4×4 keypad, 16×2 I2C LCD, MG90S servo, green/red/yellow LEDs (+ 220 Ω), active buzzer, 5 V 2 A supply. (An optional 470 µF capacitor across 5 V and GND next to the servo helps if the ESP32 resets when the servo moves.)
Pin map and wiring: [docs/Smart_Lock_Wiring_Guide.pdf](docs/Smart_Lock_Wiring_Guide.pdf).

## Structure
| Folder | What |
| --- | --- |
| `app/` | Flutter app (Android) |
| `firmware/lock_esp32/` | ESP32 sketch (Arduino IDE) |
| `simulator/` | Python fake ESP32 to test the app without hardware |
| `docs/` | Wiring guide |

## Setup
1. **Broker:** create an EMQX Cloud Serverless deployment, then add a user under Authentication. You need the address, port 8883 (TLS), username and password.
2. **Secrets (never committed):** copy these three files and fill them in. Use the same `kPrefix` / `PREFIX` everywhere.
   - `app/lib/secrets.example.dart` → `app/lib/secrets.dart`
   - `firmware/lock_esp32/secrets.example.h` → `firmware/lock_esp32/secrets.h`
   - `simulator/config.example.py` → `simulator/config.py`
3. **ESP32:** in Arduino IDE install the esp32 board package and the libraries MFRC522, Keypad, LiquidCrystal I2C, ESP32Servo, PubSubClient, ArduinoJson (v7). Select *ESP32 Dev Module*, open `firmware/lock_esp32/lock_esp32.ino`, upload. The Wi-Fi must be 2.4 GHz.
4. **App:**
   ```
   cd app
   flutter pub get
   flutter run
   ```
   For a release APK add `<uses-permission android:name="android.permission.INTERNET"/>` to `android/app/src/main/AndroidManifest.xml`, then `flutter build apk --release`.
5. **No hardware yet?** `pip install paho-mqtt`, then `python simulator/fake_esp32.py`.

## MQTT topics (prefix = your `kPrefix`)
| Topic | Direction | Payload |
| --- | --- | --- |
| `<prefix>/cmd` | app → lock | `{"action":"unlock"}`, `{"action":"lock"}`, `{"action":"add_otp","code":"123456","ttl_s":3600}`, `{"action":"del_otp","code":"123456"}` |
| `<prefix>/state` | lock → app (retained) | `{"locked":true}` |
| `<prefix>/log` | lock → app | `{"ts":1762560000,"method":"rfid\|keypad\|app\|otp","success":true}` |
| `<prefix>/alert` | lock → app | `{"msg":"Lockout: too many wrong attempts"}` |
| `<prefix>/status` | lock → app (retained, Last Will) | `online` / `offline` |

## Security notes
Student project. The ESP32 connects with `setInsecure()` (encrypted, but the broker certificate is not verified) and guest codes are kept in RAM, so they are lost on reboot. Do not commit `secrets.*` / `config.py`.
