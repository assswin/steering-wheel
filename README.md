# 📱🕹️ Mobile Steering Wheel Simulator (`steering-wheel`)

Transform your Android smartphone into a **wireless racing wheel with pedals, nitro, handbrake, and crash vibration** to control PC racing games over Wi-Fi — no physical steering wheel or gamepad required.

---

## 🚀 Overview

This project combines:

* **Mobile App (`app/`, Flutter + Android)**: Captures real-time landscape gravity tilt angle and multi-touch pedals/buttons, streams telemetry over UDP, and vibrates on in-game collisions.
* **Xbox 360 Controller Bridge (`udp_server/server_xbox.py`, Recommended)**: Emulates a **virtual Xbox 360 (XInput) controller** via `vgamepad` + ViGEmBus, with Need for Speed Most Wanted steering curve tuning (`DEADZONE_DEG = 2.0`, `ANTI_DEADZONE = 0.18`, `STEER_CURVE = 0.82`, `FULL_LOCK_ANGLE = 25.0`) and filtered rumble feedback sent back to the phone.
* **vJoy Joystick Bridge (`udp_server/server.py`, Legacy Option)**: Maps steering angle and throttle/brake buttons to a DirectInput **vJoy** virtual joystick.

<video src="https://github.com/user-attachments/assets/37bf3a63-b9f7-4d57-8e6d-92e49ffe99e9" width="480" height="848" controls></video>

[Demo Video](https://github.com/user-attachments/assets/37bf3a63-b9f7-4d57-8e6d-92e49ffe99e9)

---

## 📦 Features

* **Wireless UDP Input (`0.0.0.0:3333`)**: Streams `angle`, `throttle`, `brake`, `nitro`, and `handbrake` in real time over local Wi-Fi.
* **Landscape Racing Cockpit UI (`app/`)**:
  * **Steering**: Uses complementary **gyroscope + accelerometer** fusion with display-rotation metadata (`sensorData` EventChannel) for responsive landscape tilt without drift.
  * **RE-CENTER (0°)** + auto-zeroing when resting flat on a stable surface.
  * **Multi-touch controls**: Hold **THROTTLE** (RT), **BRAKE** (LT), **NITRO** (LB), and **HANDBRAKE** (A) simultaneously while steering.
  * **Crash & Curb Haptic Vibration**: Receives `rumble:<large>:<small>` packets back from `server_xbox.py` (ignoring continuous road hum below `large=45, small=80`) and triggers Android vibration via `MainActivity.kt`.

---

## 🎮 Supported Games

### 1. Recommended: Xbox 360 Mode (`udp_server/server_xbox.py` — XInput)
Because `server_xbox.py` emulates a standard Microsoft Xbox 360 controller (`XInput`), it works plug-and-play in almost any Windows PC game with controller support:

* **Directly Tested & Tuned**:
  * **Need for Speed™ Most Wanted (2012)** — Left Stick X (Steer), `RT` (Throttle), `LT` (Brake / Reverse), `LB` (Nitrous), `A` (Handbrake), plus crash rumble feedback.
* **Compatible XInput Racing & Driving Titles**:
  * *F1* series (select **Gamepad / Xbox 360 Controller** in Settings → Controls; `LB` = KERS / `A` = Select)
  * *Need for Speed* series (Heat, Unbound, Payback, Rivals, Hot Pursuit Remastered, The Run)
  * *Forza Horizon 4 / 5* and *Forza Motorsport*
  * *Assetto Corsa* / *Assetto Corsa Competizione* (Gamepad mode)
  * *BeamNG.drive*, *DiRT Rally*, *GRID*, *Euro Truck Simulator 2*, *American Truck Simulator*, *GTA V*

> **Controller Mapping (`server_xbox.py`)**
> | Mobile Control | Xbox 360 Output | Typical Game Action |
> |---|---|---|
> | Tilt Left / Right | Left Stick X (`LS`) | Steer Left / Right |
> | **THROTTLE** | Right Trigger (`RT`) | Accelerate |
> | **BRAKE** | Left Trigger (`LT`) | Brake / Reverse |
> | **NITRO** | Left Bumper (`LB`) | Nitrous / Boost / KERS |
> | **HANDBRAKE** | `A` Button | Handbrake / Drift |

### 2. Legacy Option: vJoy Mode (`udp_server/server.py` — DirectInput)
Supports games that accept generic **DirectInput** joysticks/wheels where you manually bind **X Axis** (Steering ±90°), **Button 1** (Throttle), and **Button 2** (Brake). Use Xbox 360 mode (`server_xbox.py`) for games that require XInput or hide `vJoy Device`.

---

## ⚙️ Step-by-Step Setup

### Prerequisites
* **PC**: Windows 10 / 11 + Python 3.10+
* **Phone**: Android smartphone connected to the **same Wi-Fi network** as your PC
* **Mobile Build Tool**: [Flutter SDK](https://docs.flutter.dev/get-started/install) (to build or install the APK on your phone)

### Step 1: Clone the Repository
```bash
git clone https://github.com/assswin/steering-wheel.git
cd steering-wheel
```

### Step 2: Set Up the PC Driver & Python Environment

#### Option A — Xbox 360 Mode (Recommended)
1. Install the **ViGEmBus** virtual gamepad bus driver if not already installed:
   * Download the latest release from [ViGEmBus Releases](https://github.com/nefarius/ViGEmBus/releases) and run the installer.
2. Install `vgamepad` in Python:
   ```powershell
   pip install vgamepad
   ```

#### Option B — Legacy vJoy Mode (Optional)
1. Download and install [vJoy](https://github.com/jshafer817/vJoy/releases).
2. Open **Configure vJoy**, enable **Device 1**, check **X Axis**, and ensure at least **2 buttons** are enabled.
3. Install `pyvjoy`:
   ```powershell
   pip install pyvjoy
   ```

### Step 3: Build & Install the Android App
From the `app` directory (`steering-wheel/app`):

```powershell
cd app
flutter pub get
flutter build apk --release
```

Install the generated APK (`app/build/app/outputs/flutter-apk/app-release.apk`) onto your Android phone via USB (`flutter install`) or transfer it over local HTTP (`python -m http.server 8080 --bind 0.0.0.0` inside `app/build/app/outputs/flutter-apk` and open `http://<YOUR_PC_IP>:8080/app-release.apk` in your phone's browser).

*(Alternatively, connect your phone over USB with USB Debugging enabled and run `flutter run --release` directly.)*

### Step 4: Allow UDP Port `3333` in Windows Firewall (First Time)
If Windows prompts for network access when starting Python, allow **Private networks**, or add an inbound UDP rule for port `3333` so packets from your phone reach the PC.

---

## ▶️ Step-by-Step How to Run

### 1. Find Your PC's Wi-Fi IPv4 Address
On Windows PowerShell / Command Prompt, run:
```powershell
ipconfig
```
Look under **Wireless LAN adapter Wi-Fi** (or your active LAN adapter) and note the **IPv4 Address** (for example, `192.168.1.25`).

### 2. Start the PC Virtual Controller Server
From the repository root:

* **Xbox 360 Mode (Recommended)**:
  ```powershell
  python udp_server/server_xbox.py
  ```
  Wait until you see:
  `Virtual Xbox 360 controller ready. Listening on UDP 0.0.0.0:3333`

* **OR Legacy vJoy Mode**:
  ```powershell
  python udp_server/server.py
  ```
  Follow the interactive `Enter` prompts (`Center`, `Right`, `Left`, `Button 1`, `Button 2`) to start listening on UDP `0.0.0.0:3333`.

### 3. Connect Your Phone
1. Open the **steering_wheel_sim** app on your Android phone (it runs in **landscape** mode).
2. Tap **`Tap to set IP & Port`** at the top center to open **Connection Settings**.
3. Enter:
   * **PC IPv4 Address**: `<your PC's IPv4 address from Step 1>`
   * **UDP Port**: `3333`
4. Tap **`Save & Connect`**.
5. Hold your phone comfortably in your neutral driving angle and tap **`RE-CENTER (0°)`**.

### 4. Verify Controller Input on Windows (Optional)
1. Press `Win + R`, type `joy.cpl`, and press **Enter**.
2. Select **`Controller (XBOX 360 For Windows)`** (or `vJoy Device`) and click **Properties** → **Test**.
3. Tilt the phone left/right and tap **THROTTLE**, **BRAKE**, **NITRO**, and **HANDBRAKE** — you should see smooth axis movement and button presses on screen, plus live packet logs in the Python terminal.

### 5. Launch Your Game & Play
* Start your racing game with the Python server still running in the background.
* If playing through **Steam** and controls are unresponsive or double-mapped, open the game's **Properties → Controller** in Steam and choose **Disable Steam Input** so the game reads the native virtual Xbox 360 controller directly.
* In-game, select **Gamepad / Xbox 360 Controller** in Settings → Controls (set steering deadzone to `0%`–`5%` if configurable, since `server_xbox.py` already handles deadzone and curve shaping).

---

## 🛠️ Tuning & Troubleshooting

* **Phone won't connect / no logs appear in Python**:
  * Confirm phone and PC are on the **same Wi-Fi subnet** (not Guest Wi-Fi or mobile data).
  * Re-check the PC IPv4 address (`ipconfig`) and port `3333`.
  * Allow UDP `3333` through Windows Defender Firewall.
* **Steering too sensitive / not sharp enough**:
  * Edit constants at the top of `udp_server/server_xbox.py`: `DEADZONE_DEG` (`2.0`), `FULL_LOCK_ANGLE` (`25.0`), `STEER_CURVE` (`0.82`), and `ANTI_DEADZONE` (`0.18`).
* **Steering reads slightly off-center when holding still**:
  * Hold the phone still at your preferred straight-ahead posture and tap **`RE-CENTER (0°)`**, or lay it flat briefly to trigger auto-zeroing.
* **No vibration on crashes**:
  * Confirm vibration/rumble is enabled in the game's Gameplay/Controller settings and your phone is not in battery-saver vibration lock.
