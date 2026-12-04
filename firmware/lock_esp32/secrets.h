// Copy this file to secrets.h and fill in your values (secrets.h is git-ignored).
#pragma once
const char* WIFI_SSID = "YOUR_WIFI_NAME";            // 2.4 GHz network, case-sensitive
const char* WIFI_PASS = "YOUR_WIFI_PASSWORD";

const char* MQTT_HOST = "YOUR-HOST.emqxsl.com";      // EMQX Cloud deployment address
const char* MQTT_USER = "YOUR_MQTT_USER";
const char* MQTT_PASS = "YOUR_MQTT_PASSWORD";
const char* PREFIX = "your-unique-prefix";           // must equal kPrefix in the app

// Master PINs, each 1-8 digits (the keypad entry limit is 8)
const char* PINS[] = { "1234", "0000" };

// Allowed RFID card UIDs, 4 bytes each. Scan a card, copy the UID printed in the Serial Monitor.
const byte ALLOWED_UIDS[][4] = {
  {0xDE, 0xAD, 0xBE, 0xEF},
};
