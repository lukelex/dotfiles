.pragma library

const functions = { sqrt: Math.sqrt, abs: Math.abs, round: Math.round, floor: Math.floor, ceil: Math.ceil }
const precedence = { "+": 1, "-": 1, "*": 2, "/": 2, "^": 3 }

// A missing operand or closing parenthesis is normal while typing. Keep it
// distinct from a complete expression that cannot produce a real number.
function evaluate(text) {
  if (text.length > 512) return { error: "Expression too long" }
  const source = text.trim().toLowerCase().replace(/×/g, "*").replace(/÷/g, "/").replace(/−/g, "-")
  let pos = 0

  function peek() {
    while (/\s/.test(source.charAt(pos))) ++pos
    return source.charAt(pos)
  }

  function finite(value) {
    if (!Number.isFinite(value)) throw new Error("Result outside the real number range")
    return value
  }

  function operand(depth) {
    const token = peek()
    if (!token) throw new Error("")
    if (token === "+" || token === "-") {
      ++pos
      const value = expression(3, depth + 1)
      return token === "-" ? -value : value
    }
    const rest = source.slice(pos)
    const number = rest.match(/^(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?/)
    if (number) {
      pos += number[0].length
      if (/^e[+-]?$/.test(source.slice(pos))) throw new Error("")
      return finite(Number(number[0]))
    }
    if (rest === ".") throw new Error("")
    const name = rest.match(/^[a-z]+/)?.[0] ?? ""
    pos += name.length
    if (name === "pi") return Math.PI
    if (name === "e") return Math.E
    if (name && !Object.keys(functions).includes(name)) {
      if (pos === source.length && ["pi", ...Object.keys(functions)].some(word => word.startsWith(name)))
        throw new Error("")
      throw new Error("Unknown function or constant")
    }
    if (!peek()) throw new Error("")
    if (peek() !== "(") throw new Error(name ? "Expected ( after " + name : "Expected a number")
    ++pos
    const value = expression(1, depth + 1)
    if (!peek()) throw new Error("")
    if (peek() !== ")") throw new Error("Expected )")
    ++pos
    if (name === "sqrt" && value < 0) throw new Error("Cannot take the square root of a negative number")
    return name ? finite(functions[name](value)) : value
  }

  function expression(minimum, depth) {
    if (depth > 48) throw new Error("Expression nested too deeply")
    let left = operand(depth)
    while (precedence[peek()] >= minimum) {
      const op = source[pos++]
      // Exponentiation associates right; the other operations associate left.
      const right = expression(precedence[op] + (op === "^" ? 0 : 1), depth + 1)
      if (op === "/" && right === 0) throw new Error("Cannot divide by zero")
      if (op === "+") left += right
      else if (op === "-") left -= right
      else if (op === "*") left *= right
      else if (op === "/") left /= right
      else left = Math.pow(left, right)
      finite(left)
    }
    return left
  }

  try {
    const result = expression(1, 0)
    if (peek()) return { error: "Unexpected input after expression" }
    // Suppress binary floating point noise without rounding exact integers.
    return { value: String(Number.isInteger(result) ? result : Number(result.toPrecision(15))) }
  } catch (error) {
    return error.message ? { error: error.message } : {}
  }
}
