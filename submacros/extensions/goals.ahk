;Goals - how many of each item the user is after, and when it will be there
;
;Asked for on 9 December, first for the user's Coconut Belt - 1,500 Tropical
;Drinks and 500 Coconuts, the coconuts being all that is short - and meant for
;friends with goals of their own: a list of items, a target each, filled by
;hand or from a preset. Counts come off the hotbar (extensions\hotbar.ahk), so
;an item can be a goal once it has a picture in nm_image_assets\items; the
;inventory is for later. The Blender's Auto mode crafts toward these goals.
;
;Only the arithmetic is here, so ExtensionSelfTest can check it with numbers;
;reading the screen, the log and the window are in natro_macro.ahk (ba_goals*).

;The items that can be goals: those the hotbar has a picture for.
ext_goalsItems() {
	return ["Coconut", "TropicalDrink"]
}
;An item's name as the game writes it, and back.
ext_goalsName(item) {
	return (item = "TropicalDrink") ? "Tropical Drink" : item
}
ext_goalsItemOf(name) {
	local item
	for item in ext_goalsItems()
		if ((ext_goalsName(item) = name) || (item = name))
			return item
	return "None"
}
;A Blender recipe as the user gave it, 9 December, or 0 for an item whose
;recipe is not known here.
ext_goalsRecipe(item) {
	static recipes := Map("TropicalDrink", Map("Coconut", 10, "Enzymes", 2, "Oil", 2))
	return recipes.Has(item) ? recipes[item] : 0
}
;Presets fill the list. The Coconut Belt's, from the user: 1,500 Tropical
;Drinks and 500 Coconuts are the parts of its cost still to come.
ext_goalsPresetNames() {
	return ["None", "Coconut Belt"]
}
ext_goalsPreset(name) {
	return (name = "Coconut Belt") ? [["TropicalDrink", 1500], ["Coconut", 500]] : []
}
;What one of item is worth in another goal it is made from - a Tropical Drink
;is 10 Coconuts when Coconut is a goal too - so that crafting one into the
;other is no progress and no loss. [item, 1] when it is made from no other goal.
;tracked holds the goal items as keys.
ext_goalsWorth(item, tracked) {
	local r := ext_goalsRecipe(item), ing, n
	if IsObject(r)
		for ing, n in r
			if tracked.Has(ing)
				return [ing, n]
	return [item, 1]
}
;rows of the goals log, [unix, item, count] in time order, as points [unix,
;value] for each group: a group is the goals worth counted in one same item
;(ext_goalsWorth), and its value the sum of their counts at that worth. A
;point is made once every goal of the group has been read at least once.
ext_goalsSeries(rows, worth) {
	local series := Map(), latest := Map(), row, item, w, raw, v, ok, other
	for item, w in worth
		series[w[1]] := []
	for row in rows {
		if !worth.Has(row[2])
			continue
		latest[row[2]] := row[3]
		raw := worth[row[2]][1], v := 0, ok := 1
		for other, w in worth
			if (w[1] = raw) {
				if !latest.Has(other) {
					ok := 0
					break
				}
				v += latest[other] * w[2]
			}
		if ok
			series[raw].Push([row[1], v])
	}
	return series
}
;Gained per day, from the last point a day old or more (or the first there is)
;to the last one. "" over less than three hours, too little to go by.
ext_goalsPerDay(points, now) {
	local first, last, p
	if !points.Length
		return ""
	first := points[1], last := points[points.Length]
	for p in points
		if (p[1] <= now - 86400)
			first := p
	if (last[1] - first[1] < 10800)
		return ""
	return (last[2] - first[2]) * 86400 / (last[1] - first[1])
}
;When what remains will be there at perDay: 0 with nothing left, "" with
;nothing coming in.
ext_goalsDoneAt(remaining, perDay, now) {
	if (remaining <= 0)
		return 0
	if ((perDay = "") || (perDay <= 0))
		return ""
	return now + Round(remaining / perDay * 86400)
}
;The Blender's Auto mode: how many to craft now. A batch at a time - 20, the
;user's figure for Tropical Drinks (9 December) - or fewer when that is all the
;target still needs; 0 while there is not enough for that many. made is how
;many there are, have how much of the ingredient, cost how much one takes.
ext_blenderAutoAmount(made, target, have, cost, batch := 20) {
	local n := Min(batch, target - made)
	if (n <= 0)
		return 0
	return (have >= n * cost) ? n : 0
}
