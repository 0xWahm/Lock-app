/*
  Smart door lock - ESP32 firmware
  RC522 RFID + 4x4 keypad + 16x2 I2C LCD + 3 LEDs + buzzer + servo
  WiFi + MQTT (works with the Flutter app: same PREFIX, same topics)

  Libraries (Library Manager):
    MFRC522 (by GithubCommunity), Keypad (Mark Stanley), LiquidCrystal I2C (Frank de Brabander),
    ESP32Servo, PubSubClient, ArduinoJson (v7)

  Wiring
    RC522   SDA/SS 5, SCK 18, MOSI 23, MISO 19, RST -> 3V3, 3.3V -> 3V3 (NOT 5V!), GND
    LCD I2C SDA 21, SCL 22, VCC 5V (address 0x27, try 0x3F if blank)
    Keypad  rows 13,14,27,26   cols 25,33,32,15
    LEDs    green 4, red 2, yellow 0   (pin -> 220 ohm -> LED -> GND)
    Buzzer  16 (active buzzer)  ->  GND
    Servo   signal 17, power from a SEPARATE 5V 2A supply, GND shared with the ESP32,
*/
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <PubSubClient.h>
#include <ArduinoJson.h>
#include <SPI.h>
#include <MFRC522.h>
#include <Keypad.h>
#include <Wire.h>
#include <LiquidCrystal_I2C.h>
#include <ESP32Servo.h>
#include <time.h>

// ------------------------- settings you edit -------------------------
// WIFI_SSID, WIFI_PASS, MQTT_HOST, MQTT_USER, MQTT_PASS, PREFIX and PINS live in secrets.h
// (not committed). Copy secrets.example.h to secrets.h in this folder and fill it in.
#include "secrets.h"
const uint16_t MQTT_PORT = 8883;            // TLS
const int N_PINS = sizeof(PINS) / sizeof(PINS[0]);
// Allowed RFID card UIDs (4 bytes each) are in secrets.h: scan a card, copy the UID printed in the Serial Monitor.
const int N_UIDS = sizeof(ALLOWED_UIDS) / sizeof(ALLOWED_UIDS[0]);

const int SERVO_LOCKED_DEG = 0;             // door pulled closed
const int SERVO_OPEN_DEG = 95;              // door pushed open (tune on the model)
const unsigned long AUTO_RELOCK_MS = 10000;
const int MAX_WRONG = 3;
const unsigned long LOCKOUT_MS = 30000;
const unsigned long INPUT_TIMEOUT_MS = 8000;
// ---------------------------------------------------------------------

// pins
#define SS_PIN 5
#define PIN_GREEN 4
#define PIN_RED 2
#define PIN_YELLOW 0
#define PIN_BUZZER 16
#define PIN_SERVO 17

byte rowPins[4] = {13, 14, 27, 26};
byte colPins[4] = {25, 33, 32, 15};
char keys[4][4] = {
  {'1', '2', '3', 'A'},
  {'4', '5', '6', 'B'},
  {'7', '8', '9', 'C'},
  {'*', '0', '#', 'D'}};
Keypad keypad(makeKeymap(keys), rowPins, colPins, 4, 4);

MFRC522 rfid(SS_PIN, MFRC522::UNUSED_PIN);
LiquidCrystal_I2C lcd(0x27, 16, 2);
Servo servo;
WiFiClientSecure net;
PubSubClient mqtt(net);

// state
bool locked = true;
unsigned long unlockedAt = 0;
String entry = "";
unsigned long lastKeyAt = 0;
int wrongCount = 0;
unsigned long lockoutUntil = 0;
bool inLockout = false;
unsigned long lastMqttTry = 0;
unsigned long msgClearAt = 0;

struct Otp { char code[8]; unsigned long expiresAt; };
const int MAX_OTP = 10;
Otp otps[MAX_OTP];

String tCmd, tState, tLog, tAlert, tStatus;

// ------------------------- helpers -------------------------
void beep(int ms) { digitalWrite(PIN_BUZZER, HIGH); delay(ms); digitalWrite(PIN_BUZZER, LOW); }

void show(const char* l1, const char* l2 = "", unsigned long forMs = 0) {
  lcd.clear();
  lcd.setCursor(0, 0); lcd.print(l1);
  lcd.setCursor(0, 1); lcd.print(l2);
  msgClearAt = forMs ? millis() + forMs : 0;
}

void showIdle() {
  if (inLockout) return;
  show(locked ? "Smart Lock" : "Unlocked", locked ? "Card or PIN + #" : "Door open");
}

void leds() {
  digitalWrite(PIN_GREEN, !locked);
  digitalWrite(PIN_RED, locked && !inLockout);
  digitalWrite(PIN_YELLOW, WiFi.status() == WL_CONNECTED && mqtt.connected());
}

void publishState() {
  if (!mqtt.connected()) return;
  JsonDocument d;
  d["locked"] = locked;
  char buf[96];
  size_t n = serializeJson(d, buf);
  mqtt.publish(tState.c_str(), (const uint8_t*)buf, n, true);   // retained
}

void publishLog(const char* method, bool ok) {
  Serial.printf("LOG %s %s\n", method, ok ? "ok" : "FAIL");
  if (!mqtt.connected()) return;
  JsonDocument d;
  time_t now = time(nullptr);
  d["ts"] = now > 1700000000 ? (uint32_t)now : 0;   // 0 = clock not synced yet
  d["method"] = method;
  d["success"] = ok;
  char buf[96];
  size_t n = serializeJson(d, buf);
  mqtt.publish(tLog.c_str(), (const uint8_t*)buf, n, false);
}

void publishAlert(const char* msg) {
  if (!mqtt.connected()) return;
  JsonDocument d;
  d["msg"] = msg;
  char buf[128];
  size_t n = serializeJson(d, buf);
  mqtt.publish(tAlert.c_str(), (const uint8_t*)buf, n, false);
}

// ------------------------- lock actions -------------------------
void setLocked(bool lockIt) {
  locked = lockIt;
  servo.write(lockIt ? SERVO_LOCKED_DEG : SERVO_OPEN_DEG);
  if (!lockIt) unlockedAt = millis();
  publishState();
  leds();
  showIdle();
}

void grantAccess(const char* method) {
  wrongCount = 0;
  publishLog(method, true);
  beep(80);
  setLocked(false);
  show("Access granted", method, 1500);   // after setLocked so it is not overwritten
}

void denyAccess(const char* method) {
  publishLog(method, false);
  wrongCount++;
  for (int i = 0; i < 3; i++) { beep(80); delay(80); }
  if (wrongCount >= MAX_WRONG) {
    inLockout = true;
    lockoutUntil = millis() + LOCKOUT_MS;
    wrongCount = 0;
    publishAlert("Lockout: too many wrong attempts");
    show("LOCKED OUT", "Wait 30 s");
    leds();
  } else {
    show("Access denied", method, 1500);
  }
}

// ------------------------- OTP -------------------------
void addOtp(const char* code, unsigned long ttlSeconds) {
  int slot = -1;
  for (int i = 0; i < MAX_OTP; i++) {
    if (otps[i].code[0] == 0 || millis() > otps[i].expiresAt) { slot = i; break; }
  }
  if (slot < 0) slot = 0;
  strncpy(otps[slot].code, code, 7);
  otps[slot].code[7] = 0;
  otps[slot].expiresAt = millis() + ttlSeconds * 1000UL;
}

void delOtp(const char* code) {
  for (int i = 0; i < MAX_OTP; i++)
    if (strcmp(otps[i].code, code) == 0) otps[i].code[0] = 0;
}

// returns true and burns the code if it is valid (one-time use)
bool otpConsume(const String& code) {
  for (int i = 0; i < MAX_OTP; i++) {
    if (otps[i].code[0] && code == otps[i].code && millis() < otps[i].expiresAt) {
      otps[i].code[0] = 0;
      return true;
    }
  }
  return false;
}

bool pinValid(const String& code) {
  for (int i = 0; i < N_PINS; i++) {
    if (code == PINS[i]) return true;
  }
  return false;
}

// ------------------------- MQTT -------------------------
void onMessage(char* topic, byte* payload, unsigned int len) {
  JsonDocument d;
  if (deserializeJson(d, payload, len)) return;
  const char* action = d["action"] | "";
  if (!strcmp(action, "unlock")) {
    publishLog("app", true);
    wrongCount = 0;
    setLocked(false);
    show("Remote unlock", "", 1500);
  } else if (!strcmp(action, "lock")) {
    publishLog("app", true);
    setLocked(true);
  } else if (!strcmp(action, "add_otp")) {
    const char* c = d["code"] | "";
    unsigned long ttl = d["ttl_s"] | 3600;
    if (strlen(c) == 6) addOtp(c, ttl);
  } else if (!strcmp(action, "del_otp")) {
    delOtp(d["code"] | "");
  }
}

void mqttTick() {
  static unsigned long lastWifiTry = 0;
  if (WiFi.status() != WL_CONNECTED) {
    if (millis() - lastWifiTry > 10000) { lastWifiTry = millis(); WiFi.reconnect(); }
    return;
  }
  if (mqtt.connected()) { mqtt.loop(); return; }
  if (millis() - lastMqttTry < 5000) return;
  lastMqttTry = millis();
  String id = String("esp32-lock-") + String((uint32_t)ESP.getEfuseMac(), HEX);
  // Last Will: if the ESP32 loses power or WiFi, the broker publishes "offline" on its behalf
  bool ok = strlen(MQTT_USER)
      ? mqtt.connect(id.c_str(), MQTT_USER, MQTT_PASS, tStatus.c_str(), 1, true, "offline")
      : mqtt.connect(id.c_str(), tStatus.c_str(), 1, true, "offline");
  if (ok) {
    mqtt.publish(tStatus.c_str(), "online", true);
    mqtt.subscribe(tCmd.c_str(), 1);
    publishState();
    leds();
  }
}

// ------------------------- RFID -------------------------
bool uidAllowed() {
  if (rfid.uid.size < 4) return false;
  for (int i = 0; i < N_UIDS; i++) {
    if (memcmp(rfid.uid.uidByte, ALLOWED_UIDS[i], 4) == 0) return true;
  }
  return false;
}

void rfidTick() {
  if (inLockout) return;
  if (!rfid.PICC_IsNewCardPresent() || !rfid.PICC_ReadCardSerial()) return;
  Serial.print("Card UID:");
  for (byte i = 0; i < rfid.uid.size; i++) Serial.printf(" 0x%02X", rfid.uid.uidByte[i]);
  Serial.println();
  if (uidAllowed()) grantAccess("rfid"); else denyAccess("rfid");
  rfid.PICC_HaltA();
  rfid.PCD_StopCrypto1();
}

// ------------------------- keypad -------------------------
void keypadTick() {
  if (inLockout) { keypad.getKey(); return; }
  if (entry.length() && millis() - lastKeyAt > INPUT_TIMEOUT_MS) { entry = ""; showIdle(); }
  char k = keypad.getKey();
  if (!k) return;
  lastKeyAt = millis();
  beep(15);
  if (k == '*') { entry = ""; showIdle(); return; }
  if (k == '#') {
    if (entry.length() == 0) return;
    if (pinValid(entry)) grantAccess("keypad");
    else if (otpConsume(entry)) grantAccess("otp");
    else denyAccess("keypad");
    entry = "";
    return;
  }
  if (k >= '0' && k <= '9' && entry.length() < 8) {
    entry += k;
    String stars = "";
    for (unsigned i = 0; i < entry.length(); i++) stars += '*';
    show("Enter PIN", stars.c_str());
  }
}

// ------------------------- setup / loop -------------------------
void setup() {
  Serial.begin(115200);
  pinMode(PIN_GREEN, OUTPUT); pinMode(PIN_RED, OUTPUT); pinMode(PIN_YELLOW, OUTPUT);
  pinMode(PIN_BUZZER, OUTPUT);

  lcd.init(); lcd.backlight();
  show("Starting...");

  servo.setPeriodHertz(50);
  servo.attach(PIN_SERVO, 500, 2400);
  servo.write(SERVO_LOCKED_DEG);

  SPI.begin();
  rfid.PCD_Init();

  tCmd = String(PREFIX) + "/cmd";
  tState = String(PREFIX) + "/state";
  tLog = String(PREFIX) + "/log";
  tAlert = String(PREFIX) + "/alert";
  tStatus = String(PREFIX) + "/status";
  net.setInsecure();  
  mqtt.setServer(MQTT_HOST, MQTT_PORT);
  mqtt.setCallback(onMessage);
  mqtt.setBufferSize(512);

  WiFi.mode(WIFI_STA);
  WiFi.onEvent([](WiFiEvent_t e, WiFiEventInfo_t info) {
    Serial.printf("WiFi disconnect reason: %d\n", info.wifi_sta_disconnected.reason);
  }, ARDUINO_EVENT_WIFI_STA_DISCONNECTED);
  WiFi.begin(WIFI_SSID, WIFI_PASS);
  unsigned long t0 = millis();
  while (WiFi.status() != WL_CONNECTED && millis() - t0 < 15000) delay(250);
  Serial.println(WiFi.status() == WL_CONNECTED ? WiFi.localIP().toString() : "WiFi FAILED (offline mode, will retry)");
  configTime(0, 0, "pool.ntp.org");               // log timestamps are UTC epoch; the app shows local time

  leds();
  showIdle();
}

void loop() {
  mqttTick();
  rfidTick();
  keypadTick();
  leds();

  if (inLockout) {
    long left = (long)(lockoutUntil - millis());
    if (left <= 0) { inLockout = false; leds(); showIdle(); }
    else {
      char b[17]; snprintf(b, sizeof b, "Wait %ld s", left / 1000 + 1);
      lcd.setCursor(0, 1); lcd.print(b); lcd.print("   ");
    }
  }

  if (!locked && millis() - unlockedAt > AUTO_RELOCK_MS) setLocked(true);
  if (msgClearAt && millis() > msgClearAt) { msgClearAt = 0; showIdle(); }
  delay(5);
}