from gpiozero import Motor
import sys
import tty
import termios

left_motor = Motor(
forward=17,
backward=18
)
right_motor = Motor(
forward=22,
backward=23
)

SPEED = 1.0

def get_key():
	fd = sys.stdin.fileno()
	old_settings = termios.tcgetattr(fd)
	try:
		tty.setraw(fd)
		return sys.stdin.read(1)
	finally:
		termios.tcsetattr(fd, termios.TCSADRAIN, old_settings)


print("""
RC CAR

W = Forward
S = Backward
A = left
D = RIGHT
X = STOP
Q = Quit


Speed = 40%

""")

try:
	while True:
		key = get_key().lower()

		if key == "w":
			robot.forward(SPEED)
			print("FORWARD")
		elif key == "s":
			robot.backward(SPEED)
			print("BACKWARD")
		elif key == "a":
			robot.left(SPEED)
			print("LEFT")
		elif key == "d":
			robot.right(SPEED)
			print("RIGHT")
		elif key == "x":
			robot.stop()
			print("STOP")
		elif key == "q":
			robot.stop()
			break
finally:
	robot.stop()
	robot.close()
