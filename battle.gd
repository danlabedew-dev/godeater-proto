extends RefCounted
## Правила боя без графики: кто где стоит, здоровье, ходы и поведение врагов.
## Всё, что произошло, копится в events - по ним main.gd рисует анимацию.

const Hex = preload("res://hex.gd")
const Hero = preload("res://hero.gd")
const Terrain = preload("res://terrain.gd")

# Числа для баланса - крутить здесь.
const FIELD_RADIUS := 4
const ENEMIES := {
	"fire": {"name": "Огонёк", "text": "Быстрый: бьёт и телепортом отскакивает.",
		"hp": 5, "move": 3, "damage": 2, "drop": {"active": "teleport", "passive": "burn"}},
	"spirit": {"name": "Лесной дух", "text": "Держится поодаль, опутывает корнями.",
		"hp": 6, "move": 1, "damage": 1, "drop": {"active": "roots", "passive": "vigor"}},
	"golem": {"name": "Голем", "text": "Медленный: бьёт вплотную и отталкивает.",
		"hp": 10, "move": 1, "damage": 2, "drop": {"active": "push", "passive": "armor"}},
}
const SPIRIT_RANGE := 3
const SPIRIT_ROOT_TURNS := 2  # сколько ходов химера стоит в корнях
const SPIRIT_ROOT_COOLDOWN := 3  # ходов духа между корнями
const HERO_ROOT_TURNS := 3  # сколько ходов враг стоит в корнях химеры
const FIRE_JUMP := 3  # на сколько клеток от химеры отскакивает Огонёк
const GOLEM_PUSH := 2
const SPAWNS: Array[Vector2i] = [Vector2i(3, -2), Vector2i(1, -4), Vector2i(4, 0)]

var hero: Hero
var terrain: Terrain
var wave: int
var hero_pos := Vector2i(-3, 2)
var hero_hp: int
var shield: int
var hero_turn := true
# Три отдельных запаса на ход: движение, атака, активка.
var move_left: int
var attacked := false
var active_used := false
var root_left := 0  # сколько ходов химера ещё в корнях, считая текущий
var root_pending := 0  # корни подействуют со следующего хода химеры
var cooldowns := {}  # id активки -> сколько ходов ещё ждать
var enemies: Array[Dictionary] = []
var events: Array[Dictionary] = []


## field = null - местность генерируется случайно.
func _init(chimera: Hero = null, wave_number := 1, kinds: Array = [], field: Terrain = null) -> void:
	hero = chimera if chimera else Hero.new()
	wave = wave_number
	hero_hp = hero.max_hp()  # перед каждым боем здоровье полное
	shield = hero.shield()
	move_left = hero.move_range()
	if kinds.is_empty():
		# Первый бой - двое случайных, дальше все трое.
		kinds = ENEMIES.keys()
		if wave == 1:
			kinds.remove_at(randi() % kinds.size())
	for i in kinds.size():
		add_enemy(kinds[i], SPAWNS[i])
	terrain = field
	if terrain == null:
		terrain = Terrain.new()
		var rng := RandomNumberGenerator.new()
		rng.seed = randi()
		terrain.generate(rng, [hero_pos] + enemies.map(func(e): return e.pos), FIELD_RADIUS)


func add_enemy(kind: String, at: Vector2i) -> Dictionary:
	var info: Dictionary = ENEMIES[kind]
	var hp: int = info.hp + maxi(wave - 2, 0)
	# rooted - ходов в корнях, wade - накоплено движения на переход реки.
	var enemy := {"kind": kind, "pos": at, "hp": hp, "max_hp": hp,
		"damage": info.damage + maxi(wave - 1, 0) / 4, "burn": 0, "rooted": 0, "root_wait": 0, "wade": 0}
	enemies.append(enemy)
	return enemy


# --- Поле ---

func in_field(cell: Vector2i) -> bool:
	return Hex.distance(cell, Vector2i.ZERO) <= FIELD_RADIUS


func enemy_at(cell: Vector2i) -> Dictionary:
	for enemy in enemies:
		if enemy.hp > 0 and enemy.pos == cell:
			return enemy
	return {}


func is_free(cell: Vector2i) -> bool:
	return in_field(cell) and not terrain.boulders.has(cell) and cell != hero_pos and enemy_at(cell).is_empty()


func living() -> Array:
	return enemies.filter(func(e): return e.hp > 0)


func is_over() -> bool:
	return hero_hp <= 0 or living().is_empty()


func free_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for q in range(-FIELD_RADIUS, FIELD_RADIUS + 1):
		for r in range(-FIELD_RADIUS, FIELD_RADIUS + 1):
			if is_free(Vector2i(q, r)):
				cells.append(Vector2i(q, r))
	return cells


## Самые дешёвые пути по свободным клеткам: клетка -> {"cost", "path"}.
## penalty - добавка к цене клетки для ИИ, чтобы он обходил опасное.
func routes(start: Vector2i, budget: int, penalty := Callable()) -> Dictionary:
	var found := {start: {"cost": 0, "path": []}}
	var open: Array[Vector2i] = [start]
	while not open.is_empty():
		var cell: Vector2i = open.pop_front()
		for dir in Hex.DIRECTIONS:
			var n: Vector2i = cell + dir
			if not is_free(n):
				continue
			var cost: int = found[cell].cost + terrain.cost(n)
			if penalty.is_valid():
				cost += penalty.call(n)
			if cost <= budget and (not found.has(n) or cost < found[n].cost):
				found[n] = {"cost": cost, "path": found[cell].path + [n]}
				open.append(n)
	return found


# --- Ход химеры ---

func hero_rooted() -> bool:
	return root_left > 0


## Клетки, куда хватит движения: клетка -> {"cost", "path"}.
func hero_moves() -> Dictionary:
	if not hero_turn or hero_rooted() or move_left <= 0 or is_over():
		return {}
	var found := routes(hero_pos, move_left)
	found.erase(hero_pos)
	return found


func can_attack(enemy: Dictionary) -> bool:
	return hero_turn and not attacked and not is_over() and not enemy.is_empty() and enemy.hp > 0 and Hex.distance(hero_pos, enemy.pos) == 1


func enemies_in_sight(distance: int) -> Array:
	return living().filter(func(e): return Hex.distance(hero_pos, e.pos) <= distance and terrain.has_sight(hero_pos, e.pos)).map(func(e): return e.pos)


## Клетки, на которые можно навести активку.
func targets(id: String) -> Array:
	match id:
		"spike":
			return enemies_in_sight(Hero.SPIKE_RANGE)
		"roots":
			return enemies_in_sight(Hero.ROOTS_RANGE)
		"teleport":
			if hero_rooted():
				return []
			return free_cells().filter(func(c): return Hex.distance(hero_pos, c) <= Hero.TELEPORT_RANGE)
		"push":
			return living().filter(func(e): return Hex.distance(hero_pos, e.pos) == 1).map(func(e): return e.pos)
	return []


func can_use(id: String) -> bool:
	if not hero_turn or active_used or is_over() or not hero.actives.has(id) or cooldowns.get(id, 0) > 0:
		return false
	return not targets(id).is_empty()


func has_action() -> bool:
	if not hero_moves().is_empty() or living().any(func(e): return can_attack(e)):
		return true
	return hero.actives.any(func(id): return can_use(id))


func end_turn_if_spent() -> void:
	if not has_action():
		end_hero_turn()


func hero_move(cell: Vector2i) -> Array:
	var found := hero_moves()
	if not found.has(cell):
		return []
	move_left -= found[cell].cost
	move_unit(null, found[cell].path)
	end_turn_if_spent()
	return found[cell].path


func hero_attack(cell: Vector2i) -> bool:
	var enemy := enemy_at(cell)
	if not can_attack(enemy):
		return false
	attacked = true
	hit_enemy(enemy, hero.damage())
	end_turn_if_spent()
	return true


func use_active(id: String, cell := Vector2i.ZERO) -> bool:
	if not can_use(id):
		return false
	if Hero.ACTIVES[id].target != "" and not targets(id).has(cell):
		return false
	# +1, потому что счётчик уменьшается уже в начале следующего своего хода.
	cooldowns[id] = int(Hero.ACTIVES[id].cooldown) + 1
	active_used = true
	match id:
		"spike":
			hit_enemy(enemy_at(cell), Hero.SPIKE_DAMAGE)
		"roots":
			enemy_at(cell).rooted = HERO_ROOT_TURNS
			events.append({"type": "text", "at": cell, "text": "корни"})
		"teleport":
			events.append({"type": "teleport", "who": null, "to": cell})
			hero_pos = cell
			enter_cell(null, cell)
		"push":
			for at in targets(id):
				var enemy := enemy_at(at)
				var path := push_path(hero_pos, enemy.pos, Hero.PUSH_DISTANCE)
				move_unit(enemy, path)
				hit_enemy(enemy, Hero.PUSH_DAMAGE, false)
	end_turn_if_spent()
	return true


func hit_enemy(enemy: Dictionary, amount: int, ignites := true) -> void:
	if enemy.hp <= 0:
		return
	enemy.hp = maxi(enemy.hp - amount, 0)
	events.append({"type": "text", "at": enemy.pos, "text": "-%d" % amount})
	if ignites and hero.burn_turns() > 0:
		enemy.burn = hero.burn_turns()  # повторный удар обновляет, не складывает
		if terrain.ignite(enemy.pos):
			events.append({"type": "text", "at": enemy.pos, "text": "пожар"})


func end_hero_turn() -> void:
	if not is_over():
		hero_turn = false


# --- Перемещения и местность ---

## who = null - химера, иначе враг. Горящее дерево ранит на каждом входе.
func move_unit(who: Variant, path: Array) -> void:
	var done := []
	for cell in path:
		done.append(cell)
		if who == null:
			hero_pos = cell
		else:
			who.pos = cell
		var sets_fire: bool = who != null and (who.kind == "fire" or who.burn > 0) and terrain.is_tree(cell)
		if terrain.is_burning(cell) or sets_fire:
			events.append({"type": "walk", "who": who, "path": done})
			done = []
			enter_cell(who, cell)
			if (hero_hp <= 0 if who == null else who.hp <= 0):
				return
	if done:
		events.append({"type": "walk", "who": who, "path": done})


## Что происходит с тем, кто оказался на клетке.
func enter_cell(who: Variant, cell: Vector2i) -> void:
	if terrain.is_burning(cell):
		if who == null:
			events.append({"type": "text", "at": cell, "text": damage_hero(Terrain.BURN_DAMAGE)})
		else:
			hit_enemy(who, Terrain.BURN_DAMAGE, false)
	elif who != null and (who.kind == "fire" or who.burn > 0) and terrain.ignite(cell):
		events.append({"type": "text", "at": cell, "text": "пожар"})


## Куда отлетит тот, кого толкают от from: по прямой, пока клетки свободны.
func push_path(from: Vector2i, target: Vector2i, distance: int) -> Array:
	var dir := target - from
	var path := []
	var at := target
	for step in distance:
		if not is_free(at + dir):
			break
		at += dir
		path.append(at)
	return path


# --- Ходы врагов ---

## Урон химере с учётом щита. Возвращает надпись для поля.
func damage_hero(amount: int) -> String:
	var absorbed := mini(shield, amount)
	shield -= absorbed
	var dealt := amount - absorbed
	hero_hp = maxi(hero_hp - dealt, 0)
	return "-%d" % dealt if dealt > 0 else "щит"


func hit_hero(enemy: Dictionary) -> void:
	events.append({"type": "attack", "who": enemy, "text": damage_hero(enemy.damage)})


func ai_penalty(cell: Vector2i, kind: String) -> int:
	var extra := 0
	if terrain.is_burning(cell):
		extra += 3
	if kind == "fire" and terrain.river.has(cell):
		extra += 3
	return extra


## Пройти по пути, сколько хватит движения. Если на реку не хватает, копим на следующий ход.
func walk_enemy(enemy: Dictionary, path: Array) -> void:
	var budget: int = ENEMIES[enemy.kind].move + enemy.wade
	enemy.wade = 0
	var steps := []
	for cell in path:
		var cost := terrain.cost(cell)
		if cost > budget:
			if steps.is_empty():
				enemy.wade = budget
			break
		budget -= cost
		steps.append(cell)
	move_unit(enemy, steps)


## Идти к клетке рядом с химерой, обходя других.
func approach(enemy: Dictionary) -> void:
	if Hex.distance(enemy.pos, hero_pos) <= 1:
		return
	var found := routes(enemy.pos, 999, ai_penalty.bind(enemy.kind))
	var best := {}
	for cell in found:
		if Hex.distance(cell, hero_pos) == 1 and (best.is_empty() or found[cell].cost < best.cost):
			best = found[cell]
	if best.is_empty():  # все подходы заняты - встать как можно ближе
		var near: Vector2i = enemy.pos
		for cell in found:
			if Hex.distance(cell, hero_pos) < Hex.distance(near, hero_pos):
				near = cell
		best = found[near]
	walk_enemy(enemy, best.path)


func act_fire(enemy: Dictionary) -> void:
	if not enemy.rooted:
		approach(enemy)
	if enemy.hp <= 0 or Hex.distance(enemy.pos, hero_pos) != 1:
		return
	hit_hero(enemy)
	if terrain.ignite(hero_pos):
		events.append({"type": "text", "at": hero_pos, "text": "пожар"})
	if enemy.rooted:
		return
	var away := free_cells().filter(func(c): return Hex.distance(c, hero_pos) == FIRE_JUMP)
	if away.is_empty():
		return
	away.sort_custom(func(a, b): return ai_penalty(a, "fire") * 10 + Hex.distance(a, enemy.pos) < ai_penalty(b, "fire") * 10 + Hex.distance(b, enemy.pos))
	events.append({"type": "teleport", "who": enemy, "to": away[0]})
	enemy.pos = away[0]
	enter_cell(enemy, away[0])


## Чем меньше, тем духу удобнее: дистанция 3 и чтобы химеру было видно.
func spirit_score(cell: Vector2i) -> float:
	var score := float(absi(Hex.distance(cell, hero_pos) - SPIRIT_RANGE))
	if not terrain.has_sight(cell, hero_pos):
		score += 0.5
	return score + ai_penalty(cell, "spirit")


func act_spirit(enemy: Dictionary) -> void:
	if not enemy.rooted:
		# Соседние клетки плюс своя; реку дух переходит, накопив движение.
		var best: Vector2i = enemy.pos
		for dir in Hex.DIRECTIONS:
			var n: Vector2i = enemy.pos + dir
			if is_free(n) and spirit_score(n) < spirit_score(best):
				best = n
		if best != enemy.pos:
			walk_enemy(enemy, [best])
	var can_root: bool = enemy.root_wait == 0
	enemy.root_wait = maxi(enemy.root_wait - 1, 0)
	if enemy.hp <= 0 or Hex.distance(enemy.pos, hero_pos) > SPIRIT_RANGE or not terrain.has_sight(enemy.pos, hero_pos):
		return
	if can_root:
		enemy.root_wait = SPIRIT_ROOT_COOLDOWN
		root_pending = SPIRIT_ROOT_TURNS
		events.append({"type": "text", "at": hero_pos, "text": "корни"})
	else:
		hit_hero(enemy)


func act_golem(enemy: Dictionary) -> void:
	if not enemy.rooted:
		approach(enemy)
	if enemy.hp <= 0 or Hex.distance(enemy.pos, hero_pos) != 1:
		return
	hit_hero(enemy)
	if hero_hp > 0:
		move_unit(null, push_path(enemy.pos, hero_pos, GOLEM_PUSH))


func enemy_act(enemy: Dictionary) -> void:
	if hero_turn or hero_hp <= 0 or enemy.hp <= 0:
		return
	# Горящий враг, стоящий на дереве, поджигает его.
	if enemy.burn > 0:
		if terrain.ignite(enemy.pos):
			events.append({"type": "text", "at": enemy.pos, "text": "пожар"})
	match enemy.kind:
		"fire":
			act_fire(enemy)
		"spirit":
			act_spirit(enemy)
		"golem":
			act_golem(enemy)
	enemy.rooted = maxi(enemy.rooted - 1, 0)
	if enemy.kind == "fire" and terrain.river.has(enemy.pos):
		hit_enemy(enemy, Terrain.RIVER_DAMAGE, false)
	if enemy.burn > 0:
		enemy.burn -= 1
		hit_enemy(enemy, Hero.BURN_DAMAGE, false)


## Конец раунда: пожар расползается, химера получает новый ход.
func start_hero_turn() -> void:
	if is_over():
		return
	terrain.tick()
	hero_turn = true
	move_left = hero.move_range()
	attacked = false
	active_used = false
	root_left = maxi(root_left - 1, 0)
	if root_pending > 0:
		root_left = root_pending
		root_pending = 0
	for id in cooldowns:
		cooldowns[id] = maxi(cooldowns[id] - 1, 0)
