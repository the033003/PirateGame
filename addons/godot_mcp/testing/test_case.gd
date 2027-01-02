extends RefCounted
## Optional base for built-in runner tests:
##   extends "res://addons/godot_mcp/testing/test_case.gd"
## A failed check logs an error (so the test fails) and the test goes on, reporting every failure.


func assert_eq(actual: Variant, expected: Variant, message: String = "") -> void:
	if not _same(actual, expected):
		_fail("expected %s, got %s" % [var_to_str(expected), var_to_str(actual)], message)


func assert_ne(actual: Variant, unexpected: Variant, message: String = "") -> void:
	if _same(actual, unexpected):
		_fail("expected anything but %s" % var_to_str(unexpected), message)


func assert_true(condition: Variant, message: String = "") -> void:
	if not condition:
		_fail("expected true, got %s" % var_to_str(condition), message)


func assert_false(condition: Variant, message: String = "") -> void:
	if condition:
		_fail("expected false, got %s" % var_to_str(condition), message)


func assert_null(value: Variant, message: String = "") -> void:
	if value != null:
		_fail("expected null, got %s" % var_to_str(value), message)


func assert_not_null(value: Variant, message: String = "") -> void:
	if value == null:
		_fail("expected a value, got null", message)


func assert_almost_eq(
	actual: float, expected: float, tolerance: float = 0.00001, message: String = ""
) -> void:
	if absf(actual - expected) > tolerance:
		_fail("expected %s ± %s, got %s" % [expected, tolerance, actual], message)


func fail(message: String) -> void:
	_fail(message, "")


func _same(a: Variant, b: Variant) -> bool:
	var numbers: Array = [TYPE_INT, TYPE_FLOAT]
	if typeof(a) in numbers and typeof(b) in numbers:
		return (
			a == b
			if typeof(a) == TYPE_INT and typeof(b) == TYPE_INT
			else is_equal_approx(float(a), float(b))
		)
	return typeof(a) == typeof(b) and a == b


func _fail(what: String, message: String) -> void:
	push_error("Check failed: %s%s" % [what, (" (%s)" % message) if not message.is_empty() else ""])
