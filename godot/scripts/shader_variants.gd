extends RefCounted
## El mismo shader con otro número en una de sus líneas `#define`: así cada uno lleva dentro solo lo que usa. Se compilan una vez y los
## comparten todas las obras abiertas.

static var _made := {} # [shader, marca, valor] -> Shader


static func of(shader: Shader, mark: String, value: int) -> Shader:
	var line := "#define %s " % mark
	var from := shader.code.find(line)
	assert(from >= 0, "%s no tiene la marca %s" % [shader.resource_path, mark])
	from += line.length()
	var digits := 0
	while shader.code[from + digits].is_valid_int():
		digits += 1
	if shader.code.substr(from, digits).to_int() == value:
		return shader
	var key := [shader, mark, value]
	if not _made.has(key):
		var other := Shader.new()
		other.code = shader.code.substr(0, from) + str(value) + shader.code.substr(from + digits)
		_made[key] = other
	return _made[key]
