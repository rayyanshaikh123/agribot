"""PS5 control test for the 4WD rover.

Hardware assumed by this script:
    GPIO 16 -> L298N IN1    (left side reverse)
    GPIO 20 -> L298N IN2    (left side forward)
    GPIO 21 -> L298N IN3    (right side reverse)
    GPIO 26 -> L298N IN4    (right side forward)

The front and rear motors on each side are wired in parallel to one L298N
channel. Keep the ENA and ENB jumpers fitted: this script deliberately uses
only on/off direction signals, not PWM speed control.
"""

import sys
import time

import pygame
from gpiozero import OutputDevice


# L298N input pins (BCM numbering, not physical pin numbers).
LEFT_FORWARD_PIN = 20
LEFT_REVERSE_PIN = 16
RIGHT_FORWARD_PIN = 26
RIGHT_REVERSE_PIN = 21

# DualSense mappings reported by the existing controller test script.
LEFT_STICK_X_AXIS = 0
L2_AXIS = 2
R2_AXIS = 5
L1_BUTTON = 4
CIRCLE_BUTTON = 1

AXIS_DEADZONE = 0.20
LOOP_DELAY_SECONDS = 0.03


class RoverDrive:
    """Safe, non-PWM control of the two L298N motor channels."""

    def __init__(self):
        # initial_value=False guarantees the rover is stopped at startup.
        self.left_forward = OutputDevice(LEFT_FORWARD_PIN, initial_value=False)
        self.left_reverse = OutputDevice(LEFT_REVERSE_PIN, initial_value=False)
        self.right_forward = OutputDevice(RIGHT_FORWARD_PIN, initial_value=False)
        self.right_reverse = OutputDevice(RIGHT_REVERSE_PIN, initial_value=False)
        self.stop()

    def _set_side(self, forward_pin, reverse_pin, direction):
        """direction is 1 (forward), -1 (reverse), or 0 (stop)."""
        if direction > 0:
            reverse_pin.off()
            forward_pin.on()
        elif direction < 0:
            forward_pin.off()
            reverse_pin.on()
        else:
            forward_pin.off()
            reverse_pin.off()

    def set_tracks(self, left, right):
        self._set_side(self.left_forward, self.left_reverse, left)
        self._set_side(self.right_forward, self.right_reverse, right)

    def stop(self):
        self.set_tracks(0, 0)

    def close(self):
        self.stop()
        self.left_forward.close()
        self.left_reverse.close()
        self.right_forward.close()
        self.right_reverse.close()


def trigger_pressed(axis_value):
    """Convert a DualSense trigger axis (-1 released, +1 pressed) to bool."""
    return axis_value > -1.0 + AXIS_DEADZONE


def get_direction(controller):
    """Return the requested left/right track directions from the controller."""
    l2 = trigger_pressed(controller.get_axis(L2_AXIS))
    r2 = trigger_pressed(controller.get_axis(R2_AXIS))
    steering = controller.get_axis(LEFT_STICK_X_AXIS)

    # Both triggers, or no trigger, is always a stop command.
    if l2 == r2:
        return 0, 0

    direction = 1 if r2 else -1

    # Hold L1 and move the stick to spin in place.
    if controller.get_button(L1_BUTTON):
        if steering < -AXIS_DEADZONE:
            return -1, 1
        if steering > AXIS_DEADZONE:
            return 1, -1
        return 0, 0

    # Normal steering stops the inside side. This avoids PWM with EN jumpers.
    if steering < -AXIS_DEADZONE:
        return 0, direction
    if steering > AXIS_DEADZONE:
        return direction, 0
    return direction, direction


def wait_for_controller():
    print("Waiting for a PS5 controller (Ctrl+C to quit)...")
    while pygame.joystick.get_count() == 0:
        pygame.event.pump()
        time.sleep(0.5)

    controller = pygame.joystick.Joystick(0)
    controller.init()
    print(f"Connected: {controller.get_name()}")
    return controller


def print_controls():
    print("\n4WD rover control test")
    print("R2: forward | L2: reverse | left stick: steer")
    print("Hold L1 + left stick: spin in place")
    print("Circle: latched emergency stop | both triggers: stop | Ctrl+C: quit\n")


def main():
    drive = RoverDrive()
    controller = None
    emergency_stopped = False

    try:
        pygame.init()
        pygame.joystick.init()
        controller = wait_for_controller()
        print_controls()

        while True:
            for event in pygame.event.get():
                if event.type == pygame.QUIT:
                    return
                if event.type == pygame.JOYDEVICEREMOVED:
                    drive.stop()
                    emergency_stopped = True
                    print("Controller disconnected: motors stopped.")
                    controller = wait_for_controller()

            # Circle latches a stop. Release both triggers before driving again.
            if controller.get_button(CIRCLE_BUTTON):
                emergency_stopped = True
                drive.stop()
            elif emergency_stopped:
                if not (
                    trigger_pressed(controller.get_axis(L2_AXIS))
                    or trigger_pressed(controller.get_axis(R2_AXIS))
                ):
                    emergency_stopped = False
                    print("Emergency stop released.")
                drive.stop()
            else:
                drive.set_tracks(*get_direction(controller))

            time.sleep(LOOP_DELAY_SECONDS)

    except KeyboardInterrupt:
        print("\nStopping rover...")
    except Exception as error:
        print(f"Controller error: {error}", file=sys.stderr)
        raise
    finally:
        drive.close()
        pygame.quit()
        print("Motors stopped; GPIO released.")


if __name__ == "__main__":
    main()
