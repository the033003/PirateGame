extends RefCounted


## Visible Controls on screen whose text equals `text` (case-insensitive), else contains it.
static func controls_with_text(
	tree: SceneTree, text: String, all: bool = false, unfiltered: bool = false
) -> Array:
	var needle: String = text.strip_edges().to_lower()
	var exact: Array = []
	var partial: Array = []
	if needle.is_empty() and not unfiltered:
		return exact
	var stack: Array[Node] = [tree.root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for i: int in range(n.get_child_count() - 1, -1, -1):
			stack.append(n.get_child(i))
		if not n is Control or not (n as Control).is_visible_in_tree():
			continue
		var c: Control = n
		var shown: String = shown_text(c).strip_edges().to_lower()
		if (shown.is_empty() and not unfiltered) or not visible_rect(c).has_area():
			continue
		if unfiltered or shown == needle:
			exact.append(c)
		elif shown.contains(needle):
			partial.append(c)
	if all:
		return exact + partial
	return exact if not exact.is_empty() else partial


## Only the unclipped portion can be clicked, e.g. inside a ScrollContainer.
static func visible_rect(c: Control) -> Rect2:
	var rect: Rect2 = c.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, c.size)
	rect = rect.intersection(c.get_viewport().get_visible_rect())
	if c.self_modulate.a == 0:
		return Rect2()
	var item: CanvasItem = c
	while item and rect.has_area():
		if item.modulate.a == 0:
			return Rect2()
		if item != c and item is Control and (item as Control).clip_contents:
			var bounds: Rect2 = Rect2(Vector2.ZERO, (item as Control).size)
			rect = rect.intersection(item.get_global_transform_with_canvas() * bounds)
		item = item.get_parent() as CanvasItem
	return rect


static func shown_text(c: Control) -> String:
	if c is LineEdit and (c as LineEdit).secret:
		return ""
	if c is RichTextLabel:
		return (c as RichTextLabel).get_parsed_text()
	var t: Variant = c.get("text")
	if typeof(t) != TYPE_STRING:
		return ""
	return c.atr(t)
