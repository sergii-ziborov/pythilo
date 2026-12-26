"""Core Motion samples as tuples, or None while no sample is available."""

from pythilo_runtime.ios import call as _call


def start_updates():
    """Start device motion updates. Raises RuntimeError on unsupported hardware."""
    _call("motion.start_updates")


def stop_updates():
    """Stop motion updates."""
    _call("motion.stop_updates")


def _reading(operation):
    data = _call(operation)
    return None if data is None else tuple(data)


def get_gravity():
    """Gravity vector (x, y, z) in g."""
    return _reading("motion.get_gravity")


def get_user_acceleration():
    """Acceleration without gravity (x, y, z) in g."""
    return _reading("motion.get_user_acceleration")


def get_attitude():
    """Orientation (roll, pitch, yaw) in radians."""
    return _reading("motion.get_attitude")


def get_magnetic_field():
    """Magnetic field (x, y, z) in microteslas and a calibration accuracy code."""
    return _reading("motion.get_magnetic_field")
