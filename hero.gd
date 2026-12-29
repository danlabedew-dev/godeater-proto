extends RefCounted
## Химера между боями: статы, активки, пассивки и то, что даёт пожирание.

# Числа для баланса - крутить здесь.
const BASE_HP := 14
const BASE_DAMAGE := 3
const BASE_MOVE := 2
const MAX_ACTIVES := 3
const START_ACTIVE := "spike"

# cooldown - сколько своих ходов активка недоступна после применения.
# target: "enemy" - кликнуть по врагу, "cell" - по клетке, "" - срабатывает сразу.
const ACTIVES := {
	"spike": {"name": "Костяной шип", "text": "2 урона врагу до 3 клеток", "cooldown": 2, "target": "enemy"},
	"teleport": {"name": "Телепорт", "text": "прыжок до 3 клеток, без траты движения", "cooldown": 3, "target": "cell"},
	"roots": {"name": "Корни", "text": "враг до 3 клеток стоит 3 хода", "cooldown": 3, "target": "enemy"},
	"push": {"name": "Отталкивание", "text": "соседей на 2 клетки прочь, 1 урон", "cooldown": 2, "target": ""},
}
const SPIKE_DAMAGE := 2
const SPIKE_RANGE := 3
const ROOTS_RANGE := 3
const TELEPORT_RANGE := 3
const PUSH_DISTANCE := 2
const PUSH_DAMAGE := 1
const BURN_DAMAGE := 1  # урон горения за один ход врага

# base - прибавка от первой копии.
const PASSIVES := {
	"burn": {"name": "Горение", "stat": "хода горения от ваших ударов", "base": 2},
	"vigor": {"name": "Древесная жизнь", "stat": "здоровья", "base": 4},
	"armor": {"name": "Каменная броня", "stat": "щита на каждый бой", "base": 2},
}

var actives: Array[String] = [START_ACTIVE]
var passives := {}  # id -> сколько копий
var devoured := 0


## Убывающая отдача: каждая следующая копия даёт вдвое меньше, но не меньше 1.
static func copy_bonus(id: String, copy: int) -> int:
	return maxi(1, int(PASSIVES[id].base) >> (copy - 1))


func passive_total(id: String) -> int:
	var total := 0
	for copy in range(1, passives.get(id, 0) + 1):
		total += copy_bonus(id, copy)
	return total


func max_hp() -> int:
	return BASE_HP + passive_total("vigor")


func damage() -> int:
	return BASE_DAMAGE


func move_range() -> int:
	return BASE_MOVE


func burn_turns() -> int:
	return passive_total("burn")


func shield() -> int:
	return passive_total("armor")


func slots_full() -> bool:
	return actives.size() >= MAX_ACTIVES


## Что подтянулось с врага: его активка, если её ещё нет, или его пассивка.
func roll_reward(drop: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	if not actives.has(drop.active) and rng.randf() < 0.5:
		return {"kind": "active", "id": drop.active}
	return {"kind": "passive", "id": drop.passive}


func add_passive(id: String) -> void:
	passives[id] = passives.get(id, 0) + 1


## false - слоты полные, нужно выбрать, что заменить.
func add_active(id: String) -> bool:
	if slots_full() or actives.has(id):
		return false
	actives.append(id)
	return true


func replace_active(slot: int, id: String) -> void:
	actives[slot] = id
