extends Node2D
## Картинка и управление. Правила лежат в battle.gd, hero.gd и terrain.gd.

const Hex = preload("res://hex.gd")
const Battle = preload("res://battle.gd")
const Hero = preload("res://hero.gd")
const Terrain = preload("res://terrain.gd")

const BASE_SIZE := Vector2(1920, 1080)
const HEX_SIZE := 57.0
const ART := HEX_SIZE / 42.0  # фигурки нарисованы под гекс 42
const ORIGIN := Vector2(690, 530)
const WINDOWED_SIZE := Vector2i(1280, 720)  # размер окна после F11
const INK := Color.BLACK
const PAPER := Color.WHITE
const SHADE := Color(0.84, 0.84, 0.84)

var hero: Hero
var battle: Battle
var rng := RandomNumberGenerator.new()
var busy := false  # анимация, ход врагов или открыто окно - поле не принимает клики
var hero_draw := Vector2.ZERO
var aiming := -1  # слот активки, для которой выбирают цель
var rewards: Array = []  # враги, с которых ещё не получена добыча
var hover := Vector2i(99, 99)
var message := ""
var pending := ""  # активка, ждущая выбора слота
var next_action := Callable()  # что делает Enter в открытом окне

var message_label: Label
var wave_label: Label
var stats_label: Label
var passives_label: Label
var enemies_label: Label
var skill_buttons: Array[Button] = []
var end_button: Button
var overlay: ColorRect
var overlay_center: CenterContainer
var overlay_box: VBoxContainer


func _ready() -> void:
	rng.randomize()
	build_ui()
	get_viewport().size_changed.connect(fit_window)
	fit_window()
	restart()


func restart() -> void:
	hero = Hero.new()
	start_battle(1)


func start_battle(wave: int) -> void:
	battle = Battle.new(hero, wave)
	busy = false
	pending = ""
	aiming = -1
	rewards = []
	next_action = Callable()
	overlay.hide()
	hero_draw = cell_center(battle.hero_pos)
	for enemy in battle.enemies:
		enemy.draw = cell_center(enemy.pos)
	message = "Ваш ход: движение, атака и активка"


func cell_center(cell: Vector2i) -> Vector2:
	return ORIGIN + Hex.to_pixel(cell, HEX_SIZE)


func _process(_delta: float) -> void:
	refresh()
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		hover = Hex.from_pixel(make_input_local(event).position - ORIGIN, HEX_SIZE)
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			click(Hex.from_pixel(make_input_local(event).position - ORIGIN, HEX_SIZE))
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			cancel_aim()
	elif event is InputEventKey and event.pressed and not event.echo:
		var key: Key = event.physical_keycode
		if key == KEY_F11:
			toggle_fullscreen()
		elif overlay.visible:
			if key in [KEY_ENTER, KEY_KP_ENTER] and next_action.is_valid():
				next_action.call()
		elif not busy:
			if key == KEY_R:
				restart()
			elif key == KEY_SPACE:
				skip_turn()
			elif key == KEY_ESCAPE:
				cancel_aim()
			elif key >= KEY_1 and key < KEY_1 + Hero.MAX_ACTIVES:
				use_skill(key - KEY_1)


func click(cell: Vector2i) -> void:
	if busy or battle.is_over() or not battle.hero_turn:
		return
	if aiming >= 0:
		if battle.use_active(hero.actives[aiming], cell):
			aiming = -1
			after_action()
		return
	var enemy := battle.enemy_at(cell)
	if not enemy.is_empty():
		if battle.attacked:
			message = "Атака в этот ход уже потрачена"
			return
		if not battle.can_attack(enemy):
			message = "Враг далеко - сначала подойдите вплотную"
			return
		busy = true
		battle.hero_attack(cell)
		await lunge(null, enemy.draw)
		after_action()
		return
	if battle.hero_move(cell).is_empty():
		return
	after_action()


func use_skill(slot: int) -> void:
	if busy or slot >= hero.actives.size():
		return
	if aiming == slot:
		cancel_aim()
		return
	var id := hero.actives[slot]
	if not battle.can_use(id):
		return
	if Hero.ACTIVES[id].target != "":
		aiming = slot
		message = "%s: выберите цель (Esc - отмена)" % Hero.ACTIVES[id].name
		return
	aiming = -1
	battle.use_active(id)
	after_action()


func toggle_fullscreen() -> void:
	var window := get_window()
	if window.mode == Window.MODE_FULLSCREEN:
		window.mode = Window.MODE_WINDOWED
		window.size = WINDOWED_SIZE
		window.move_to_center()
	else:
		window.mode = Window.MODE_FULLSCREEN


func cancel_aim() -> void:
	if aiming >= 0:
		aiming = -1
		message = "Ваш ход"


func skip_turn() -> void:
	if busy or battle.is_over() or not battle.hero_turn:
		return
	aiming = -1
	battle.end_hero_turn()
	after_action()


## Показать, что натворила химера, и передать ход, если он кончился.
func after_action() -> void:
	busy = true
	await play_events()
	if battle.is_over():
		finish()
	elif battle.hero_turn:
		busy = false
		message = "Продолжайте ход или закончите его (пробел)"
	else:
		enemy_turn()


func enemy_turn() -> void:
	message = "Ход врагов..."
	await get_tree().create_timer(0.3).timeout
	for enemy in battle.enemies:
		battle.enemy_act(enemy)
		await play_events()
		if battle.is_over():
			finish()
			return
	battle.start_hero_turn()
	busy = false
	message = "Вас опутали корни: ходить нельзя" if battle.hero_rooted() else "Ваш ход"


func play_events() -> void:
	while not battle.events.is_empty():
		var event: Dictionary = battle.events.pop_front()
		match event.type:
			"walk":
				await walk(event.who, event.path)
			"teleport":
				set_draw(event.who, cell_center(event.to))
				popup(cell_center(event.to), "прыжок")
			"attack":
				await lunge(event.who, hero_draw)
				popup(hero_draw, event.text)
			"text":
				popup(cell_center(event.at), event.text)
				await get_tree().create_timer(0.2).timeout


## Бой окончен: пожирание при победе или конец забега.
func finish() -> void:
	busy = true
	aiming = -1
	if battle.hero_hp <= 0:
		message = "Поражение. Химера пала"
		open_overlay("Химера пала", "Сожрано врагов: %d" % hero.devoured)
		add_choice("Новый забег (Enter)", restart, true)
		return
	message = "Победа!"
	rewards = battle.enemies.duplicate()
	next_reward()


## Добыча с каждого врага по очереди, потом следующий бой.
func next_reward() -> void:
	if rewards.is_empty():
		start_battle(battle.wave + 1)
		return
	var enemy: Dictionary = rewards.pop_front()
	hero.devoured += 1
	var info: Dictionary = Battle.ENEMIES[enemy.kind]
	devour(hero.roll_reward(info.drop, rng), info.name)


func devour(reward: Dictionary, from: String) -> void:
	var id: String = reward.id
	var title := "Пожирание: %s" % from
	if reward.kind == "passive":
		hero.add_passive(id)
		var info: Dictionary = Hero.PASSIVES[id]
		open_overlay(title, "Пассивка «%s»: +%d %s" % [info.name, Hero.copy_bonus(id, hero.passives[id]), info.stat])
		add_choice("Дальше (Enter)", next_reward, true)
		return
	var active: Dictionary = Hero.ACTIVES[id]
	var about := "Активка «%s»: %s" % [active.name, active.text]
	if hero.add_active(id):
		open_overlay(title, about)
		add_choice("Дальше (Enter)", next_reward, true)
		return
	pending = id
	open_overlay(title, about + "\nСлоты полные. Заменить одну из старых или не брать?")
	for slot in hero.actives.size():
		var old: Dictionary = Hero.ACTIVES[hero.actives[slot]]
		add_choice("Вместо «%s»" % old.name, take_instead.bind(slot))
	add_choice("Не брать", next_reward)


func take_instead(slot: int) -> void:
	hero.replace_active(slot, pending)
	next_reward()


# --- Интерфейс ---

func build_ui() -> void:
	var theme := make_theme()
	message_label = add_label(self, theme, Rect2(40, 40, 1300, 44), 32)
	wave_label = add_label(self, theme, Rect2(40, 88, 1300, 34), 22)

	var panel := PanelContainer.new()
	panel.theme = theme
	panel.position = Vector2(1380, 40)
	panel.size = Vector2(500, 846)
	add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	panel.add_child(column)
	add_label(column, theme, Rect2(), 36).text = "Химера"
	stats_label = add_label(column, theme, Rect2(), 28)
	column.add_child(HSeparator.new())
	add_label(column, theme, Rect2(), 30).text = "Пассивки"
	passives_label = add_label(column, theme, Rect2(), 22)
	column.add_child(HSeparator.new())
	add_label(column, theme, Rect2(), 30).text = "Враги"
	enemies_label = add_label(column, theme, Rect2(), 22)

	end_button = add_button(self, theme, "Конец хода (пробел)", skip_turn)
	end_button.add_theme_font_size_override("font_size", 26)
	end_button.position = Vector2(1380, 898)
	end_button.size = Vector2(500, 68)
	var again := add_button(self, theme, "Заново (R)", func(): if not busy: restart())
	again.add_theme_font_size_override("font_size", 22)
	again.position = Vector2(1380, 978)
	again.size = Vector2(500, 62)

	for slot in Hero.MAX_ACTIVES:
		var button := add_button(self, theme, "", use_skill.bind(slot))
		button.position = Vector2(40 + slot * 440, 944)
		button.size = Vector2(420, 96)
		button.add_theme_font_size_override("font_size", 22)
		skill_buttons.append(button)

	overlay = ColorRect.new()
	overlay.color = Color(1, 1, 1, 0.85)
	add_child(overlay)
	overlay_center = CenterContainer.new()
	overlay.add_child(overlay_center)
	var window := PanelContainer.new()
	window.theme = theme
	window.custom_minimum_size = Vector2(720, 0)
	overlay_center.add_child(window)
	overlay_box = VBoxContainer.new()
	overlay_box.add_theme_constant_override("separation", 16)
	window.add_child(overlay_box)
	overlay.hide()


## Раскладка 1920x1080 стоит по центру; если окно не ровно 16:9, по краям остаются белые поля.
func fit_window() -> void:
	var view := get_viewport_rect().size
	position = ((view - BASE_SIZE) / 2).floor()
	overlay.position = -position
	overlay.size = view
	overlay_center.size = view


func make_theme() -> Theme:
	var theme := Theme.new()
	var looks := {"normal": PAPER, "hover": SHADE, "pressed": SHADE, "disabled": PAPER}
	for state in looks:
		var box := make_box(looks[state], INK if state != "disabled" else SHADE)
		theme.set_stylebox(state, "Button", box)
	for item in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		theme.set_color(item, "Button", INK)
	theme.set_color("font_disabled_color", "Button", Color(0.55, 0.55, 0.55))
	theme.set_color("font_color", "Label", INK)
	theme.set_stylebox("panel", "PanelContainer", make_box(PAPER, INK))
	return theme


func make_box(fill: Color, border: Color) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.border_color = border
	box.set_border_width_all(2)
	box.set_content_margin_all(16)
	return box


func add_label(parent: Node, theme: Theme, rect: Rect2, font_size: int) -> Label:
	var label := Label.new()
	label.theme = theme
	label.position = rect.position
	label.size = rect.size
	label.add_theme_font_size_override("font_size", font_size)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label


func add_button(parent: Node, theme: Theme, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.theme = theme
	button.text = text
	button.focus_mode = Control.FOCUS_NONE  # пробел и Enter не должны нажимать кнопки
	button.pressed.connect(action)
	parent.add_child(button)
	return button


func open_overlay(title: String, text: String) -> void:
	for child in overlay_box.get_children():
		overlay_box.remove_child(child)
		child.queue_free()
	next_action = Callable()
	var theme: Theme = overlay_box.get_parent().theme
	add_label(overlay_box, theme, Rect2(), 38).text = title
	add_label(overlay_box, theme, Rect2(), 28).text = text
	overlay.show()


func add_choice(text: String, action: Callable, is_default := false) -> void:
	add_button(overlay_box, overlay_box.get_parent().theme, text, action).add_theme_font_size_override("font_size", 26)
	if is_default:
		next_action = action


func refresh() -> void:
	message_label.text = message
	wave_label.text = "Бой %d" % battle.wave
	if terrain_hint(hover) != "":
		wave_label.text = terrain_hint(hover)
	var under := battle.enemy_at(hover)
	if not under.is_empty():
		var about: Dictionary = Battle.ENEMIES[under.kind]
		wave_label.text = "%s. %s" % [about.name, about.text]
	var status := "  (в корнях: %d)" % battle.root_left if battle.hero_rooted() else ""
	stats_label.text = "Здоровье: %d/%d%s\nЩит: %d\nУрон: %d\nСожрано: %d\nДвижение: %d/%d\nАтака: %s\nАктивка: %s" % [
		battle.hero_hp, hero.max_hp(), status, battle.shield, hero.damage(), hero.devoured,
		battle.move_left, hero.move_range(), "потрачена" if battle.attacked else "готова", "потрачена" if battle.active_used else "готова"]
	var lines := PackedStringArray()
	for id in hero.passives:
		var info: Dictionary = Hero.PASSIVES[id]
		lines.append("%s x%d: %d (далее +%d)" % [info.name, hero.passives[id], hero.passive_total(id), Hero.copy_bonus(id, hero.passives[id] + 1)])
	passives_label.text = "\n".join(lines) if lines else "пока нет"
	var foes := PackedStringArray()
	for enemy in battle.living():
		var marks := (", горит" if enemy.burn > 0 else "") + (", в корнях: %d" % enemy.rooted if enemy.rooted > 0 else "")
		foes.append("%s: %d/%d, урон %d%s" % [Battle.ENEMIES[enemy.kind].name, enemy.hp, enemy.max_hp, enemy.damage, marks])
	enemies_label.text = "\n".join(foes)
	end_button.disabled = busy or not battle.hero_turn
	for slot in skill_buttons.size():
		var button := skill_buttons[slot]
		if slot >= hero.actives.size():
			button.text = "%d. пусто" % (slot + 1)
			button.disabled = true
			continue
		var id := hero.actives[slot]
		var info: Dictionary = Hero.ACTIVES[id]
		var wait: int = battle.cooldowns.get(id, 0)
		var state := "  (ждать: %d)" % wait if wait > 0 else ("  - выберите цель" if aiming == slot else "")
		button.text = "%d. %s%s\n%s" % [slot + 1, info.name, state, info.text]
		button.disabled = busy or not battle.can_use(id)


# --- Поле ---
# who = null - химера, иначе словарь врага.

func set_draw(who: Variant, at: Vector2) -> void:
	if who == null:
		hero_draw = at
	else:
		who.draw = at


func get_draw(who: Variant) -> Vector2:
	return hero_draw if who == null else who.draw


func walk(who: Variant, path: Array) -> void:
	for cell in path:
		var tween := create_tween()
		tween.tween_method(func(p): set_draw(who, p), get_draw(who), cell_center(cell), 0.12)
		await tween.finished


func lunge(who: Variant, target: Vector2) -> void:
	var home := get_draw(who)
	var near := home.lerp(target, 0.5)
	var tween := create_tween()
	tween.tween_method(func(p): set_draw(who, p), home, near, 0.1)
	tween.tween_method(func(p): set_draw(who, p), near, home, 0.15)
	await tween.finished


func popup(at: Vector2, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.position = at + Vector2(14, -52) * ART
	label.add_theme_font_size_override("font_size", 40)
	label.add_theme_color_override("font_color", INK)
	label.add_theme_color_override("font_outline_color", PAPER)
	label.add_theme_constant_override("outline_size", 12)
	add_child(label)
	var tween := label.create_tween()
	tween.tween_property(label, "position:y", label.position.y - 30 * ART, 0.7)
	tween.tween_callback(label.queue_free)


func _draw() -> void:
	draw_field()
	for enemy in battle.living():
		match enemy.kind:
			"fire":
				draw_fire(begin_art(enemy.draw))
			"spirit":
				draw_spirit(begin_art(enemy.draw))
			"golem":
				draw_golem(begin_art(enemy.draw))
		draw_hp(begin_art(enemy.draw), enemy.hp, enemy.max_hp)
	draw_set_transform(Vector2.ZERO)
	if battle.hero_hp > 0:
		draw_chimera(begin_art(hero_draw))
		draw_hp(begin_art(hero_draw), battle.hero_hp, hero.max_hp())
		draw_set_transform(Vector2.ZERO)


## Дальше рисуем в масштабе фигурок вокруг точки at.
func begin_art(at: Vector2) -> Vector2:
	draw_set_transform(at, 0.0, Vector2(ART, ART))
	return Vector2.ZERO


func draw_field() -> void:
	var aimed := battle.targets(hero.actives[aiming]) if aiming >= 0 else []
	var moves := battle.hero_moves() if not busy and aiming < 0 else {}
	var radius := Battle.FIELD_RADIUS
	for q in range(-radius, radius + 1):
		for r in range(-radius, radius + 1):
			var cell := Vector2i(q, r)
			if not battle.in_field(cell):
				continue
			var points := hexagon(cell_center(cell), HEX_SIZE)
			draw_colored_polygon(points, SHADE if moves.has(cell) or aimed.has(cell) else PAPER)
			points.append(points[0])
			draw_polyline(points, INK, 2.0, true)
			draw_terrain(cell)
	if busy:
		return
	if battle.in_field(hover):
		draw_ring(hover, HEX_SIZE - 5 * ART)
	# Двойная рамка: цель для удара или выбранной активки.
	for enemy in battle.living():
		var marked: bool = aimed.has(enemy.pos) if aiming >= 0 else battle.can_attack(enemy)
		if marked:
			draw_ring(enemy.pos, HEX_SIZE - 2 * ART)
			draw_ring(enemy.pos, HEX_SIZE - 8 * ART)


func draw_ring(cell: Vector2i, size: float) -> void:
	var ring := hexagon(cell_center(cell), size)
	ring.append(ring[0])
	draw_polyline(ring, INK, 4.0, true)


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


## Огонёк: язык пламени с двумя глазами.
func draw_fire(at: Vector2) -> void:
	var flame := PackedVector2Array([at + Vector2(0, -26), at + Vector2(7, -10), at + Vector2(15, -15), at + Vector2(16, 6),
		at + Vector2(8, 18), at + Vector2(-8, 18), at + Vector2(-16, 6), at + Vector2(-10, -12)])
	draw_colored_polygon(flame, PAPER)
	flame.append(flame[0])
	draw_polyline(flame, INK, 3.0, true)
	draw_circle(at + Vector2(-5, 5), 2.5, INK)
	draw_circle(at + Vector2(5, 5), 2.5, INK)


## Лесной дух: росток с круглой головой и листком.
func draw_spirit(at: Vector2) -> void:
	draw_line(at + Vector2(0, 2), at + Vector2(0, 19), INK, 4.0)
	draw_line(at + Vector2(0, 12), at + Vector2(-11, 6), INK, 3.0)
	draw_line(at + Vector2(0, 14), at + Vector2(11, 8), INK, 3.0)
	draw_circle(at + Vector2(0, -7), 12, PAPER)
	draw_arc(at + Vector2(0, -7), 12, 0, TAU, 32, INK, 2.5, true)
	draw_colored_polygon(PackedVector2Array([at + Vector2(0, -19), at + Vector2(6, -29), at + Vector2(13, -27), at + Vector2(8, -20)]), INK)
	draw_circle(at + Vector2(-4, -7), 2.0, INK)
	draw_circle(at + Vector2(5, -5), 3.0, INK)


## Голем: глыба с маленькой головой и тяжёлыми кулаками.
func draw_golem(at: Vector2) -> void:
	for part in [Rect2(at + Vector2(-15, -10), Vector2(30, 28)), Rect2(at + Vector2(-8, -24), Vector2(16, 14)),
			Rect2(at + Vector2(-27, -2), Vector2(12, 18)), Rect2(at + Vector2(15, -2), Vector2(12, 18))]:
		draw_rect(part, PAPER)
		draw_rect(part, INK, false, 3.0)
	draw_line(at + Vector2(-4, -17), at + Vector2(4, -17), INK, 3.0)


func draw_hp(at: Vector2, hp: int, max_hp: int) -> void:
	var bar := Rect2(at + Vector2(-22, 24), Vector2(44, 7))
	draw_rect(bar, PAPER)
	draw_rect(Rect2(bar.position, Vector2(bar.size.x * hp / max_hp, bar.size.y)), INK)
	draw_rect(bar, INK, false, 1.0)


# --- Местность ---

func terrain_hint(cell: Vector2i) -> String:
	if not battle.enemy_at(cell).is_empty():
		return ""
	var field := battle.terrain
	if field.boulders.has(cell):
		return "Валун: не пройти, закрывает дальнюю атаку."
	if field.is_burning(cell):
		return "Горящее дерево: вход ранит на %d. Сгорит через %d." % [Terrain.BURN_DAMAGE, field.trees[cell]]
	if field.is_tree(cell):
		return "Дерево: закрывает дальнюю атаку, может загореться."
	if field.river.has(cell):
		return "Река: вход стоит %d движения, Огоньку в ней больно." % Terrain.RIVER_COST
	return ""


func draw_terrain(cell: Vector2i) -> void:
	var field := battle.terrain
	var at := begin_art(cell_center(cell))
	if field.river.has(cell):
		for y in [-13.0, 3.0, 19.0]:
			var wave := PackedVector2Array()
			for i in 9:
				wave.append(at + Vector2(-24 + i * 6, y + (-3.0 if i % 2 else 3.0)))
			draw_polyline(wave, Color(0.45, 0.45, 0.45), 2.0, true)
	if field.boulders.has(cell):
		var rock := PackedVector2Array([Vector2(-26, 14), Vector2(-20, -10), Vector2(-4, -24), Vector2(18, -18),
			Vector2(28, 4), Vector2(18, 22), Vector2(-12, 24)])
		draw_colored_polygon(rock, Color(0.35, 0.35, 0.35))
		rock.append(rock[0])
		draw_polyline(rock, INK, 3.0, true)
	if field.is_tree(cell):
		# Крона шире фигурок, чтобы дерево было видно и под тем, кто на нём стоит.
		var crown := PackedVector2Array([Vector2(0, -34), Vector2(16, -12), Vector2(9, -12), Vector2(26, 10),
			Vector2(-26, 10), Vector2(-9, -12), Vector2(-16, -12)])
		draw_rect(Rect2(-5, 10, 10, 16), INK)
		draw_colored_polygon(crown, Color(0.62, 0.62, 0.62))
		crown.append(crown[0])
		draw_polyline(crown, INK, 2.5, true)
		if field.is_burning(cell):
			for x in [-20.0, 0.0, 20.0]:
				var base := Vector2(x, 12 if x != 0.0 else -16)
				draw_colored_polygon(PackedVector2Array([base + Vector2(-8, 8), base + Vector2(-5, -6), base + Vector2(0, 0),
					base + Vector2(2, -20), base + Vector2(9, 8)]), INK)
	draw_set_transform(Vector2.ZERO)
