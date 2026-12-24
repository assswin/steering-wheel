import math
import socket
import time
import vgamepad

UDP_IP = "0.0.0.0"
UDP_PORT = 3333
# Direct polarity: right tilt (+angle) -> right steer (+stick), left tilt (-angle) -> left steer (-stick).
INVERT_STEERING = False
# Responsive NFS curve: +/-2.0 deg straight stability, 0.18 anti-deadzone floor to clear NFS MW's
# internal controller deadzone immediately, smooth 0.82 curve, full lock by +/-25 deg.
DEADZONE_DEG = 2.0
FULL_LOCK_ANGLE = 25.0
STEER_CURVE = 0.82
ANTI_DEADZONE = 0.18
# Filter out continuous asphalt/engine buzz (large<=31, small<=73); vibrate on real crashes/curbs.
RUMBLE_LARGE_MIN = 45
RUMBLE_SMALL_MIN = 80


def angle_to_xinput(angle: float) -> float:
    """Map steering angle in degrees to anti-deadzoned XInput stick [-1.0, 1.0]."""
    if INVERT_STEERING:
        angle = -angle
    mag = abs(angle)
    if mag <= DEADZONE_DEG:
        return 0.0
    norm = min(1.0, (mag - DEADZONE_DEG) / (FULL_LOCK_ANGLE - DEADZONE_DEG))
    curved = norm ** STEER_CURVE
    scaled = ANTI_DEADZONE + (1.0 - ANTI_DEADZONE) * curved
    return math.copysign(scaled, angle)


def parse_message(message: str) -> tuple[float, int, int, int, int]:
    """Parse 'angle:<float>|throttle:<int>|brake:<int>|nitro:<int>|handbrake:<int>' UDP payload."""
    angle = 0.0
    throttle = 0
    brake = 0
    nitro = 0
    handbrake = 0
    for part in message.split("|"):
        if part.startswith("angle:"):
            angle = float(part.split(":", 1)[1])
        elif part.startswith("throttle:"):
            throttle = int(part.split(":", 1)[1])
        elif part.startswith("brake:"):
            brake = int(part.split(":", 1)[1])
        elif part.startswith("nitro:"):
            nitro = int(part.split(":", 1)[1])
        elif part.startswith("handbrake:"):
            handbrake = int(part.split(":", 1)[1])
    return angle, throttle, brake, nitro, handbrake


def _set_button(gamepad: vgamepad.VX360Gamepad, button: int, pressed: int) -> None:
    if pressed:
        gamepad.press_button(button=button)
    else:
        gamepad.release_button(button=button)


def main() -> None:
    """Bridge phone UDP steering/pedal packets to a virtual Xbox 360 controller."""
    gamepad = vgamepad.VX360Gamepad()
    # Force an initial neutral XInput report so Windows never exposes uninitialized stick offsets on boot.
    gamepad.left_joystick(x_value=1, y_value=0)
    gamepad.update()
    time.sleep(0.02)
    gamepad.reset()
    gamepad.update()
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    # Prevent Windows UDP WinError 10054 when a client closes its socket before rumble feedback arrives.
    if hasattr(socket, "SIO_UDP_CONNRESET"):
        sock.ioctl(socket.SIO_UDP_CONNRESET, False)
    sock.bind((UDP_IP, UDP_PORT))
    print(f"Virtual Xbox 360 controller ready. Listening on UDP {UDP_IP}:{UDP_PORT}", flush=True)

    last_log_t = 0.0
    last_rumble_log_t = 0.0
    last_stick = None
    last_angle = None
    last_buttons = None
    last_rumble = (0, 0)
    last_state = {"angle": 0.0, "stick": 0.0, "throttle": 0, "brake": 0, "nitro": 0, "handbrake": 0}
    phone_addr = None

    def on_rumble(client, target, large_motor, small_motor, led_number, user_data):
        nonlocal last_rumble_log_t, last_rumble
        is_impact = large_motor >= RUMBLE_LARGE_MIN or small_motor >= RUMBLE_SMALL_MIN
        out_large = large_motor if is_impact else 0
        out_small = small_motor if is_impact else 0
        rumble = (out_large, out_small)

        if phone_addr is not None and (is_impact or rumble != last_rumble):
            try:
                sock.sendto(f"rumble:{out_large}:{out_small}".encode(), phone_addr)
            except OSError:
                pass
        now = time.monotonic()
        if is_impact and rumble != last_rumble and now - last_rumble_log_t >= 0.15:
            print(
                f"RUMBLE large={large_motor} small={small_motor} | "
                f"angle={last_state['angle']:+.2f}deg stick={last_state['stick']:+.2f} "
                f"throttle={last_state['throttle']} brake={last_state['brake']} "
                f"nitro={last_state['nitro']} handbrake={last_state['handbrake']}",
                flush=True,
            )
            last_rumble_log_t = now
        last_rumble = rumble

    gamepad.register_notification(callback_function=on_rumble)

    try:
        while True:
            try:
                data, addr = sock.recvfrom(1024)
            except ConnectionResetError:
                phone_addr = None
                continue
            phone_addr = addr
            message = data.decode().strip()
            try:
                angle, throttle, brake, nitro, handbrake = parse_message(message)
                stick_x = angle_to_xinput(angle)
                last_state = {
                    "angle": angle,
                    "stick": stick_x,
                    "throttle": throttle,
                    "brake": brake,
                    "nitro": nitro,
                    "handbrake": handbrake,
                }
                gamepad.left_joystick_float(x_value_float=stick_x, y_value_float=0.0)
                gamepad.right_trigger_float(value_float=1.0 if throttle else 0.0)
                gamepad.left_trigger_float(value_float=1.0 if brake else 0.0)
                # LB = Nitro (NFS Most Wanted) / KERS (F1 2014); A = Handbrake (NFS) / Select (F1).
                _set_button(gamepad, vgamepad.XUSB_BUTTON.XUSB_GAMEPAD_LEFT_SHOULDER, nitro)
                _set_button(gamepad, vgamepad.XUSB_BUTTON.XUSB_GAMEPAD_A, handbrake)
                gamepad.update()

                now = time.monotonic()
                buttons = (throttle, brake, nitro, handbrake)
                moved = (
                    last_stick is None
                    or abs(stick_x - last_stick) >= 0.03
                    or last_angle is None
                    or abs(angle - last_angle) >= 2.0
                )
                if buttons != last_buttons or (now - last_log_t >= 0.15 and moved):
                    print(
                        f"angle={angle:+.2f}deg stick={stick_x:+.2f} throttle={throttle} brake={brake} nitro={nitro} handbrake={handbrake}",
                        flush=True,
                    )
                    last_log_t = now
                    last_stick = stick_x
                    last_angle = angle
                    last_buttons = buttons
            except Exception as e:
                print(f"Failed to process message: {e}", flush=True)
    finally:
        gamepad.reset()
        gamepad.update()
        sock.close()


if __name__ == "__main__":
    main()
