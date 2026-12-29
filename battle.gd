extends RefCounted
## Правила боя без графики: кто где стоит, сколько здоровья, чей ход.

const Hex = preload("res://hex.gd")

# Числа для баланса - крутить здесь.
const FIELD_RADIUS := 4
const HERO_MAX_HP := 10
const HERO_MOVE := 2
const HERO_DAMAGE := 3
const ENEMY_MAX_HP := 9
const ENEMY_MOVE := 1
const ENEMY_DAMAGE := 2

var hero_pos := Vector2i(-3, 2)
var enemy_pos := Vector2i(3, -2)
var hero_hp := HERO_MAX_HP
var enemy_hp := ENEMY_MAX_HP
var hero_turn := true
var hero_moved := false


func in_field(cell: Vector2i) -> bool:
	return Hex.distance(cell, Vector2i.ZERO) <= FIELD_RADIUS


func is_over() -> bool:
	return hero_hp <= 0 or enemy_hp <= 0


## Клетки, куда химера может пойти сейчас: клетка -> путь до неё.
func hero_moves() -> Dictionary:
	var paths := {}
	if not hero_turn or hero_moved or is_over():
		return paths
	var frontier: Array[Vector2i] = [hero_pos]
	paths[hero_pos] = []
	for step in HERO_MOVE:
		var next: Array[Vector2i] = []
		for cell in frontier:
			for dir in Hex.DIRECTIONS:
				var n: Vector2i = cell + dir
				if in_field(n) and n != enemy_pos and not paths.has(n):
					paths[n] = paths[cell] + [n]
					next.append(n)
		frontier = next
	paths.erase(hero_pos)
	return paths


func hero_can_attack() -> bool:
	return hero_turn and not is_over() and Hex.distance(hero_pos, enemy_pos) == 1


## Возвращает пройденный путь. Пустой массив - туда пойти нельзя.
## Если после шага бить некого, ход сразу переходит врагу.
func hero_move(cell: Vector2i) -> Array:
	var paths := hero_moves()
	if not paths.has(cell):
		return []
	hero_pos = cell
	hero_moved = true
	if not hero_can_attack():
		end_hero_turn()
	return paths[cell]


func hero_attack() -> bool:
	if not hero_can_attack():
		return false
	enemy_hp = maxi(enemy_hp - HERO_DAMAGE, 0)
	end_hero_turn()
	return true


func end_hero_turn() -> void:
	if not is_over():
		hero_turn = false


## Ход врага: подойти, и если химера рядом - ударить.
func enemy_act() -> Dictionary:
	var result := {"path": [], "attacked": false}
	if hero_turn or is_over():
		return result
	# Препятствий на поле нет, поэтому хватает шага "туда, где ближе".
	for step in ENEMY_MOVE:
		if Hex.distance(enemy_pos, hero_pos) <= 1:
			break
		var best := enemy_pos
		for dir in Hex.DIRECTIONS:
			var n: Vector2i = enemy_pos + dir
			if in_field(n) and n != hero_pos and Hex.distance(n, hero_pos) < Hex.distance(best, hero_pos):
				best = n
		enemy_pos = best
		result.path.append(best)
	if Hex.distance(enemy_pos, hero_pos) == 1:
		hero_hp = maxi(hero_hp - ENEMY_DAMAGE, 0)
		result.attacked = true
	hero_turn = true
	hero_moved = false
	return result
