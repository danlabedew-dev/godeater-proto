extends RefCounted
## Математика гексов. Клетка задаётся Vector2i(q, r) - "осевые" координаты,
## гексы стоят остриём вверх, центр поля - (0, 0).

const DIRECTIONS: Array[Vector2i] = [
	Vector2i(1, 0), Vector2i(1, -1), Vector2i(0, -1),
	Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(0, 1),
]


static func distance(a: Vector2i, b: Vector2i) -> int:
	var d := a - b
	return (absi(d.x) + absi(d.y) + absi(d.x + d.y)) / 2


static func to_pixel(cell: Vector2i, size: float) -> Vector2:
	return Vector2(size * sqrt(3.0) * (cell.x + cell.y / 2.0), size * 1.5 * cell.y)


static func from_pixel(point: Vector2, size: float) -> Vector2i:
	var q := (sqrt(3.0) / 3.0 * point.x - point.y / 3.0) / size
	var r := (2.0 / 3.0 * point.y) / size
	var s := -q - r
	var rq := roundf(q)
	var rr := roundf(r)
	var rs := roundf(s)
	# Округляем так, чтобы сумма q + r + s осталась нулём.
	if absf(rq - q) > absf(rr - r) and absf(rq - q) > absf(rs - s):
		rq = -rr - rs
	elif absf(rr - r) > absf(rs - s):
		rr = -rq - rs
	return Vector2i(int(rq), int(rr))
