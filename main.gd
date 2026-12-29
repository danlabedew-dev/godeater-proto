extends Node2D
## Картинка и управление. Правила лежат в battle.gd.

const Hex = preload("res://hex.gd")
const Battle = preload("res://battle.gd")

const HEX_SIZE := 42.0
const ORIGIN := Vector2(480, 390)
const INK := Color.BLACK
const PAPER := Color.WHITE
const SHADE := Color(0.84, 0.84, 0.84)

var battle: Battle
var busy := false  # идёт анимация или ход врага - клики не принимаются
var hero_draw := Vector2.ZERO
var enemy_draw := Vector2.ZERO
var hover := Vector2i(99, 99)
var message := ""


func _ready() -> void:
	restart()


func restart() -> void:
	battle = Battle.new()
	busy = false
	hero_draw = cell_center(battle.hero_pos)
	enemy_draw = cell_center(battle.enemy_pos)
	message = "Ваш ход: кликните на серую клетку"


func cell_center(cell: Vector2i) -> Vector2:
	return ORIGIN + Hex.to_pixel(cell, HEX_SIZE)


func _process(_delta: float) -> void:
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		hover = Hex.from_pixel(make_input_local(event).position - ORIGIN, HEX_SIZE)
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		click(Hex.from_pixel(make_input_local(event).position - ORIGIN, HEX_SIZE))
	elif event is InputEventKey and event.pressed and not event.echo and not busy:
		if event.physical_keycode == KEY_R:
			restart()
		elif event.physical_keycode == KEY_SPACE and not battle.is_over():
			battle.end_hero_turn()
			enemy_turn()


func click(cell: Vector2i) -> void:
	if busy or battle.is_over() or not battle.hero_turn:
		return
	if cell == battle.enemy_pos:
		if not battle.hero_can_attack():
			message = "Враг далеко - сначала подойдите вплотную"
			return
		busy = true
		battle.hero_attack()
		await lunge("hero_draw", enemy_draw)
		popup(enemy_draw, "-%d" % Battle.HERO_DAMAGE)
		enemy_turn()
		return
	var path := battle.hero_move(cell)
	if path.is_empty():
		return
	busy = true
	await walk("hero_draw", path)
	if battle.hero_turn:
		busy = false
		message = "Враг рядом: кликните по нему, чтобы ударить (пробел - пропустить)"
	else:
		enemy_turn()


func enemy_turn() -> void:
	busy = true
	if battle.is_over():
		finish()
		return
	var current := battle  # на случай перезапуска во время пауз
	message = "Ход врага..."
	await get_tree().create_timer(0.4).timeout
	if current != battle:
		return
	var result := battle.enemy_act()
	await walk("enemy_draw", result.path)
	if result.attacked:
		await lunge("enemy_draw", hero_draw)
		popup(hero_draw, "-%d" % Battle.ENEMY_DAMAGE)
	if battle.is_over():
		finish()
		return
	busy = false
	if battle.hero_can_attack():
		message = "Ваш ход: ударьте врага или отойдите"
	else:
		message = "Ваш ход: кликните на серую клетку"


func finish() -> void:
	busy = false
	message = "Победа! Химера победила. R - заново" if battle.enemy_hp <= 0 else "Поражение. Химера пала. R - заново"


func walk(property: String, path: Array) -> void:
	for cell in path:
		var tween := create_tween()
		tween.tween_property(self, property, cell_center(cell), 0.15)
		await tween.finished


func lunge(property: String, target: Vector2) -> void:
	var home: Vector2 = get(property)
	var tween := create_tween()
	tween.tween_property(self, property, home.lerp(target, 0.5), 0.1)
	tween.tween_property(self, property, home, 0.15)
	await tween.finished


func popup(at: Vector2, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.position = at + Vector2(14, -52)
	label.add_theme_font_size_override("font_size", 28)
	label.add_theme_color_override("font_color", INK)
	label.add_theme_color_override("font_outline_color", PAPER)
	label.add_theme_constant_override("outline_size", 8)
	add_child(label)
	var tween := label.create_tween()
	tween.tween_property(label, "position:y", label.position.y - 30, 0.7)
	tween.tween_callback(label.queue_free)


func _draw() -> void:
	draw_field()
	if battle.enemy_hp > 0:
		draw_enemy(enemy_draw)
		draw_hp(enemy_draw, battle.enemy_hp, Battle.ENEMY_MAX_HP)
	if battle.hero_hp > 0:
		draw_chimera(hero_draw)
		draw_hp(hero_draw, battle.hero_hp, Battle.HERO_MAX_HP)
	write(Vector2(0, 40), message, 22)
	write(Vector2(0, 70), "Химера: %d/%d     Враг: %d/%d" % [battle.hero_hp, Battle.HERO_MAX_HP, battle.enemy_hp, Battle.ENEMY_MAX_HP], 18)
	write(Vector2(0, 708), "Левый клик - ходить и бить     Пробел - пропустить     R - заново", 15)


func draw_field() -> void:
	var moves := battle.hero_moves() if not busy else {}
	var radius := Battle.FIELD_RADIUS
	for q in range(-radius, radius + 1):
		for r in range(-radius, radius + 1):
			var cell := Vector2i(q, r)
			if not battle.in_field(cell):
				continue
			var points := hexagon(cell_center(cell), HEX_SIZE)
			draw_colored_polygon(points, SHADE if moves.has(cell) else PAPER)
			points.append(points[0])
			draw_polyline(points, INK, 1.5, true)
	if battle.in_field(hover) and not busy:
		var mark := hexagon(cell_center(hover), HEX_SIZE - 5)
		mark.append(mark[0])
		draw_polyline(mark, INK, 3.0, true)
	if battle.hero_can_attack() and not busy:
		# Двойная рамка: этого врага можно ударить.
		for size in [HEX_SIZE - 2, HEX_SIZE - 8]:
			var ring := hexagon(cell_center(battle.enemy_pos), size)
			ring.append(ring[0])
			draw_polyline(ring, INK, 3.0, true)


func hexagon(center: Vector2, size: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in 6:
		points.append(center + Vector2.from_angle(deg_to_rad(60 * i - 30)) * size)
	return points


## Заглушка химеры: чёрный зверь с рогами и хвостом.
func draw_chimera(at: Vector2) -> void:
	draw_polyline(PackedVector2Array([at + Vector2(-12, 10), at + Vector2(-26, 8), at + Vector2(-27, -10)]), INK, 4.0, true)
	draw_circle(at + Vector2(0, 4), 17, INK)
	draw_colored_polygon(PackedVector2Array([at + Vector2(-13, -6), at + Vector2(-17, -27), at + Vector2(-3, -12)]), INK)
	draw_colored_polygon(PackedVector2Array([at + Vector2(13, -6), at + Vector2(17, -27), at + Vector2(3, -12)]), INK)
	draw_circle(at + Vector2(-6, 0), 3.5, PAPER)
	draw_circle(at + Vector2(6, 0), 3.5, PAPER)


## Заглушка врага: белый квадратный болван с крестами вместо глаз.
func draw_enemy(at: Vector2) -> void:
	var body := Rect2(at + Vector2(-15, -16), Vector2(30, 34))
	draw_rect(body, PAPER)
	draw_rect(body, INK, false, 4.0)
	for x in [-6.0, 6.0]:
		var eye := at + Vector2(x, -5)
		draw_line(eye + Vector2(-3, -3), eye + Vector2(3, 3), INK, 2.0, true)
		draw_line(eye + Vector2(-3, 3), eye + Vector2(3, -3), INK, 2.0, true)
	draw_line(at + Vector2(-7, 8), at + Vector2(7, 8), INK, 2.0)


func draw_hp(at: Vector2, hp: int, max_hp: int) -> void:
	var bar := Rect2(at + Vector2(-22, 24), Vector2(44, 7))
	draw_rect(bar, PAPER)
	draw_rect(Rect2(bar.position, Vector2(bar.size.x * hp / max_hp, bar.size.y)), INK)
	draw_rect(bar, INK, false, 1.0)


func write(at: Vector2, text: String, size: int) -> void:
	draw_string(ThemeDB.fallback_font, at, text, HORIZONTAL_ALIGNMENT_CENTER, 960, size, INK)
