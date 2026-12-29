extends RefCounted
## Местность боя: деревья, валуны, река, их случайная расстановка и пожар.

const Hex = preload("res://hex.gd")

# Числа - крутить здесь.
const TREES_MIN := 1
const TREES_MAX := 10
const NEAR_TREE_WEIGHT := 0.5  # шанс дерева рядом с деревом: на 50% меньше
const BOULDERS_MIN := 1
const BOULDERS_MAX := 2
const BOULDER_SIZE_MAX := 3  # 1 гекс, 2 соседних или 3 треугольником
const BURN_ROUNDS := 3  # сколько раундов горит дерево, потом пропадает
const BURN_DAMAGE := 2  # урон за вход на горящее дерево
const RIVER_COST := 2  # сколько движения стоит вход в реку
const RIVER_DAMAGE := 1  # урон Огоньку, закончившему ход в реке

var trees := {}  # клетка -> сколько раундов ещё гореть, 0 - целое
var boulders := {}  # клетка -> true
var river := {}  # клетка -> true


func is_tree(cell: Vector2i) -> bool:
	return trees.has(cell)


func is_burning(cell: Vector2i) -> bool:
	return trees.get(cell, 0) > 0


func ignite(cell: Vector2i) -> bool:
	if not trees.has(cell) or trees[cell] > 0:
		return false
	trees[cell] = BURN_ROUNDS
	return true


## Конец раунда: огонь переходит на соседние деревья, догоревшие пропадают.
func tick() -> void:
	var burning := trees.keys().filter(func(c): return trees[c] > 0)
	var caught := {}
	for cell in burning:
		for dir in Hex.DIRECTIONS:
			if trees.get(cell + dir, -1) == 0:
				caught[cell + dir] = true
	for cell in burning:
		trees[cell] -= 1
		if trees[cell] == 0:
			trees.erase(cell)
	for cell in caught:
		ignite(cell)


func cost(cell: Vector2i) -> int:
	return RIVER_COST if river.has(cell) else 1


## Закрывает ли клетка дальнюю атаку: целое дерево или валун.
func blocks_sight(cell: Vector2i) -> bool:
	return boulders.has(cell) or trees.get(cell, -1) == 0


## Видно ли b из a. Если линия идёт по границе клеток, хватает одной свободной стороны.
func has_sight(a: Vector2i, b: Vector2i) -> bool:
	for side in [1.0, -1.0]:
		if not Hex.line(a, b, side).any(blocks_sight):
			return true
	return false


# --- Генерация ---

## keep_free - клетки химеры и врагов: на них ничего не ставим.
func generate(rng: RandomNumberGenerator, keep_free: Array, radius: int) -> void:
	var cells: Array[Vector2i] = []
	for q in range(-radius, radius + 1):
		for r in range(-radius, radius + 1):
			if Hex.distance(Vector2i(q, r), Vector2i.ZERO) <= radius:
				cells.append(Vector2i(q, r))
	for attempt in 200:
		trees.clear()
		boulders.clear()
		river.clear()
		if not make_river(rng, cells, keep_free, radius):
			continue
		make_boulders(rng, cells, keep_free, radius)
		if not all_reachable(keep_free, radius):
			continue
		make_trees(rng, cells, keep_free)
		return
	# На практике не случается: лучше поле без валунов, чем запертый враг.
	boulders.clear()


func pick(rng: RandomNumberGenerator, list: Array) -> Variant:
	return list[rng.randi_range(0, list.size() - 1)]


## Река от края до края: идём к дальней крайней клетке, всякий раз приближаясь.
func make_river(rng: RandomNumberGenerator, cells: Array, keep_free: Array, radius: int) -> bool:
	var edge := cells.filter(func(c): return Hex.distance(c, Vector2i.ZERO) == radius and not keep_free.has(c))
	var at: Vector2i = pick(rng, edge)
	var goal: Vector2i = pick(rng, edge)
	if Hex.distance(at, goal) < radius:
		return false
	river[at] = true
	while at != goal:
		var steps := []
		for dir in Hex.DIRECTIONS:
			var n: Vector2i = at + dir
			if cells.has(n) and not keep_free.has(n) and Hex.distance(n, goal) < Hex.distance(at, goal):
				steps.append(n)
		if steps.is_empty():
			return false
		at = pick(rng, steps)
		river[at] = true
	return true


func make_boulders(rng: RandomNumberGenerator, cells: Array, keep_free: Array, radius: int) -> void:
	var free := func(c): return Hex.distance(c, Vector2i.ZERO) <= radius and not keep_free.has(c) and not river.has(c) and not boulders.has(c)
	var wanted := rng.randi_range(BOULDERS_MIN, BOULDERS_MAX)
	var placed := 0
	while placed < wanted:
		var size := rng.randi_range(1, BOULDER_SIZE_MAX)
		var first: Vector2i = pick(rng, cells)
		var turn := rng.randi_range(0, 5)
		var shape := [first, first + Hex.DIRECTIONS[turn], first + Hex.DIRECTIONS[(turn + 1) % 6]].slice(0, size)
		if not shape.all(free):
			continue
		for cell in shape:
			boulders[cell] = true
		placed += 1


## Можно ли от химеры (первая клетка списка) дойти до всех остальных мимо валунов.
func all_reachable(keep_free: Array, radius: int) -> bool:
	var seen := {keep_free[0]: true}
	var queue: Array = [keep_free[0]]
	while not queue.is_empty():
		var cell: Vector2i = queue.pop_back()
		for dir in Hex.DIRECTIONS:
			var n: Vector2i = cell + dir
			if Hex.distance(n, Vector2i.ZERO) <= radius and not boulders.has(n) and not seen.has(n):
				seen[n] = true
				queue.append(n)
	return keep_free.all(func(c): return seen.has(c))


func make_trees(rng: RandomNumberGenerator, cells: Array, keep_free: Array) -> void:
	for i in rng.randi_range(TREES_MIN, TREES_MAX):
		var free := cells.filter(func(c): return not keep_free.has(c) and not river.has(c) and not boulders.has(c) and not trees.has(c))
		var weights := free.map(func(c): return NEAR_TREE_WEIGHT if Hex.DIRECTIONS.any(func(d): return trees.has(c + d)) else 1.0)
		var total := 0.0
		for w in weights:
			total += w
		var roll := rng.randf() * total
		for n in free.size():
			roll -= weights[n]
			if roll <= 0.0 or n == free.size() - 1:
				trees[free[n]] = 0
				break
