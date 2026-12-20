.pragma library

// Small, deliberately non-extensible arithmetic grammar for the launcher.
// There are no variables, function calls, evaluation APIs or external processes.
function calculate(query) {
    var text = String(query || "").trim();
    if (!text || (text.charAt(0) !== "=" && text.charAt(text.length - 1) !== "="))
        return null;
    var display = text.charAt(0) === "=" ? text.slice(1).trim() : text.slice(0, -1).trim();
    var cappedDisplay = display.length > 160 ? display.slice(0, 157) + "…" : display;
    function error(message) { return { result: "", expression: cappedDisplay, error: message }; }
    if (!display) return error("Введите выражение");
    if (display.length > 160) return error("Выражение слишком длинное");
    var input = display.replace(/−/g, "-").replace(/×/g, "*").replace(/÷/g, "/");
    var i = 0;
    function skip() {
        while (i < input.length && /\s/.test(input.charAt(i))) i++;
    }
    function peek() { skip(); return input.charAt(i); }
    function bounded(n) {
        if (!isFinite(n) || Math.abs(n) > 1e100) throw "Слишком большое число";
        return n;
    }
    function atom(depth) {
        var c = peek();
        if (c === "(") {
            i++;
            var v = sum(depth + 1);
            if (peek() !== ")") throw "Не хватает закрывающей скобки";
            i++;
            return v;
        }
        var pieces = /^(?:[0-9]+(?:[.,][0-9]*)?|[.,][0-9]+)/.exec(input.slice(i));
        if (!pieces) throw "Ожидается число";
        i += pieces[0].length;
        return bounded(Number(pieces[0].replace(",", ".")));
    }
    function signed(depth) {
        if (depth > 32) throw "Слишком много вложенных операций";
        var c = peek();
        if (c === "+" || c === "-") {
            i++;
            var value = signed(depth + 1);
            return c === "-" ? -value : value;
        }
        var base = atom(depth);
        if (peek() === "^") {
            i++;
            var exponent = signed(depth + 1);
            if (base === 0 && exponent < 0) throw "Деление на ноль";
            var p = Math.pow(base, exponent);
            if (isNaN(p)) throw "Степень не даёт действительного числа";
            return bounded(p);
        }
        return base;
    }
    function product(depth) {
        var v = signed(depth);
        while (true) {
            var c = peek();
            if (c !== "*" && c !== "/" && c !== "%") return v;
            i++;
            var right = signed(depth);
            if ((c === "/" || c === "%") && right === 0) throw "Деление на ноль";
            v = bounded(c === "*" ? v * right : c === "/" ? v / right : v % right);
        }
    }
    function sum(depth) {
        var v = product(depth);
        while (true) {
            var c = peek();
            if (c !== "+" && c !== "-") return v;
            i++;
            var right = product(depth);
            v = bounded(c === "+" ? v + right : v - right);
        }
    }
    try {
        var n = sum(0);
        if (peek()) throw "Неожиданный символ: " + input.charAt(i);
        // Keep answers readable, e.g. 0.1 + 0.2 is shown as 0.3.
        var rounded = Number(n.toPrecision(14));
        return { result: String(rounded), expression: display, error: "" };
    } catch (e) {
        return error(typeof e === "string" ? e : "Не удалось вычислить выражение");
    }
}
