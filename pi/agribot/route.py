"""Simulated drive for demos without the rover: a lawnmower pattern along crop rows.

The robot has no GPS module yet, so its position is the configured spot. With
SIMULATE_ROUTE on, it instead drives up and down rows centred on that spot, back
and forth for ever, so the app's field map can show it moving. The position is
worked out from the clock, not from when the service started, so a restart does
not send the robot back to the start, and backend/src/tools/seed-demo-farm.js can
draw the same route for the hours before (keep the two in step).
"""

import math

METRES_PER_DEGREE = 111320.0


def route_point(elapsed, rows=6, row_length=48.0, row_gap=7.0, speed=0.8, bearing=90.0):
    """(east, north) metres from the centre and heading in degrees after `elapsed` seconds.

    Rows run along `bearing` (90 = east-west rows) and the robot steps to the
    next row 90 degrees anticlockwise of it.
    """
    legs = []  # (u0, v0, u1, v1): u along the rows, v across them
    u0, v0 = -row_length / 2, -(rows - 1) * row_gap / 2
    for row in range(rows):
        v = v0 + row * row_gap
        start, end = (u0, -u0) if row % 2 == 0 else (-u0, u0)
        legs.append((start, v, end, v))
        if row < rows - 1:
            legs.append((end, v, end, v + row_gap))
    total = sum(math.hypot(b[2] - b[0], b[3] - b[1]) for b in legs)

    # Out along the rows, then back the same way.
    distance = (elapsed * speed) % (2 * total)
    backwards = distance > total
    if backwards:
        distance = 2 * total - distance
    u, v, du, dv = legs[-1][2], legs[-1][3], 1.0, 0.0
    for au, av, bu, bv in legs:
        length = math.hypot(bu - au, bv - av)
        if distance <= length:
            t = distance / length
            u, v = au + (bu - au) * t, av + (bv - av) * t
            du, dv = (au - bu, av - bv) if backwards else (bu - au, bv - av)
            break
        distance -= length

    # Turn the row frame to the map: u along the bearing, v 90 degrees anticlockwise of it.
    b = math.radians(bearing)
    along, across = (math.sin(b), math.cos(b)), (-math.cos(b), math.sin(b))
    east = u * along[0] + v * across[0]
    north = u * along[1] + v * across[1]
    d_east = du * along[0] + dv * across[0]
    d_north = du * along[1] + dv * across[1]
    return east, north, math.degrees(math.atan2(d_east, d_north)) % 360


def route_position(latitude, longitude, now, **route):
    """Latitude, longitude and heading along the simulated route around a centre point."""
    east, north, heading = route_point(now, **route)
    lat = latitude + north / METRES_PER_DEGREE
    lon = longitude + east / (METRES_PER_DEGREE * math.cos(math.radians(latitude)))
    return lat, lon, heading
