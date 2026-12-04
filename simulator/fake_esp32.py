"""
Fake ESP32 lock for testing the Flutter app without hardware.
It speaks the same MQTT messages as the real firmware.

    pip install paho-mqtt
    python fake_esp32.py

Copy config.example.py to config.py and fill in HOST / USER / PASS / PREFIX (same values as the app).
Type a letter + Enter in this window to simulate the physical lock:
    r  valid RFID card      k  valid keypad PIN      w  wrong PIN/card      q  quit
"""
import json, sys, threading, time
import paho.mqtt.client as mqtt

from config import HOST, USER, PASS, PREFIX   # copy config.example.py to config.py
AUTO_RELOCK_S = 10
MAX_WRONG = 3
LOCKOUT_S = 30

locked = True
unlocked_at = 0.0
wrong = 0
lockout_until = 0.0
otps = {}          # code -> expiry (time.time())

c = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id="fake-esp32")
c.username_pw_set(USER, PASS)
c.tls_set()        # uses the system CA store
# if this script dies, the broker publishes "offline" for us (Last Will)
c.will_set(f"{PREFIX}/status", "offline", qos=1, retain=True)


def pub(topic, payload, retain=False):
    c.publish(f"{PREFIX}/{topic}", json.dumps(payload), qos=1, retain=retain)


def pub_state():
    pub("state", {"locked": locked}, retain=True)


def log(method, ok):
    print(f"  LOG {method} {'OK' if ok else 'FAIL'}")
    pub("log", {"ts": int(time.time()), "method": method, "success": ok})


def set_locked(v):
    global locked, unlocked_at
    locked = v
    if not v:
        unlocked_at = time.time()
    print("  >>> LOCKED" if v else "  >>> UNLOCKED")
    pub_state()


def grant(method):
    global wrong
    wrong = 0
    log(method, True)
    set_locked(False)


def deny(method):
    global wrong, lockout_until
    log(method, False)
    wrong += 1
    if wrong >= MAX_WRONG:
        wrong = 0
        lockout_until = time.time() + LOCKOUT_S
        print(f"  !!! LOCKOUT for {LOCKOUT_S}s")
        pub("alert", {"msg": "Lockout: too many wrong attempts"})


def on_connect(cl, userdata, flags, rc, props=None):
    print("connected to broker:", rc)
    cl.subscribe(f"{PREFIX}/cmd", qos=1)
    cl.publish(f"{PREFIX}/status", "online", qos=1, retain=True)
    pub_state()


def on_message(cl, userdata, msg):
    try:
        d = json.loads(msg.payload)
    except Exception:
        return
    a = d.get("action")
    print("  cmd:", d)
    if a == "unlock":
        log("app", True); set_locked(False)
    elif a == "lock":
        log("app", True); set_locked(True)
    elif a == "add_otp":
        otps[d["code"]] = time.time() + d.get("ttl_s", 3600)
    elif a == "del_otp":
        otps.pop(d.get("code"), None)


c.on_connect = on_connect
c.on_message = on_message
c.connect(HOST, 8883, keepalive=30)
c.loop_start()

print("Commands: r = card OK, k = PIN OK, w = wrong, q = quit")


def timers():
    while True:
        time.sleep(0.5)
        if not locked and time.time() - unlocked_at > AUTO_RELOCK_S:
            set_locked(True)


threading.Thread(target=timers, daemon=True).start()

for line in sys.stdin:
    k = line.strip().lower()
    if time.time() < lockout_until and k in ("r", "k", "w"):
        print("  (locked out, input ignored)")
        continue
    if k == "r": grant("rfid")
    elif k == "k": grant("keypad")
    elif k == "w": deny("keypad")
    elif k == "q": break
c.loop_stop()
