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


## Клетки на прямой между a и b без самих концов. side = 1 или -1 решает,
## какую из двух клеток брать, когда прямая идёт ровно по их границе.
static func line(a: Vector2i, b: Vector2i, side: float) -> Array:
	var from := to_pixel(a, 1.0)
	var to := to_pixel(b, 1.0)
	var shift := (to - from).orthogonal().normalized() * 0.001 * side
	var steps := distance(a, b)
	var cells := []
	for i in range(1, steps):
		cells.append(from_pixel(from.lerp(to, float(i) / steps) + shift, 1.0))
	return cells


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
