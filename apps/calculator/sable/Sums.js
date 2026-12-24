.pragma library

// Sums as they are typed: "2 × (3 + 4)²". Angles are degrees unless
// `radians`. A result has about 12 digits.

const FUNCTIONS = ["asin", "acos", "atan", "sin", "cos", "tan", "log", "ln"];
const TOKEN = /^(\d+\.?\d*(?:e[+-]?\d+)?|\.\d+|asin|acos|atan|sin|cos|tan|log|ln|mod|ans|[-+−×÷*/^²³√π()!%e])/;

function tokens(text) {
    const out = [];
    let rest = text.replace(/\s+/g, "");
    while (rest !== "") {
        const m = rest.match(TOKEN);
        if (!m)
            return null;
        out.push({ "*": "×", "/": "÷", "-": "−" }[m[1]] || m[1]);
        rest = rest.slice(m[1].length);
    }
    return out;
}

function factorial(n) {
    if (n < 0 || Math.floor(n) !== n || n > 170)
        return NaN;
    let f = 1;
    for (let i = 2; i <= n; i++)
        f *= i;
    return f;
}

function call(name, x, radians) {
    const to = radians ? 1 : Math.PI / 180;
    // sin(180°) is 0, not 1.2e-16.
    const clean = v => Math.abs(v) < 1e-15 ? 0 : v;
    switch (name) {
    case "sin":
        return clean(Math.sin(x * to));
    case "cos":
        return clean(Math.cos(x * to));
    case "tan":
        return clean(Math.cos(x * to)) === 0 ? NaN : clean(Math.tan(x * to));
    case "asin":
        return Math.asin(x) / to;
    case "acos":
        return Math.acos(x) / to;
    case "atan":
        return Math.atan(x) / to;
    case "log":
        return Math.log(x) / Math.LN10;
    case "ln":
        return Math.log(x);
    }
    return Math.sqrt(x);
}

// { value } or { error }: "unfinished", "zero" or "wrong".
function work(text, answer, radians) {
    const t = tokens(text);
    if (!t || t.length === 0)
        return { error: t ? "unfinished" : "wrong" };
    let at = 0;
    let failed = "";
    const fail = why => {
        failed = failed || why;
        return NaN;
    };
    const starts = s => s !== undefined && (/^[\d.√π(e]/.test(s) || s === "ans" || FUNCTIONS.indexOf(s) >= 0);

    // { value, percent }: "50 + 10%" adds 10 % of 50.
    function sum() {
        let left = product();
        while (t[at] === "+" || t[at] === "−") {
            const op = t[at++];
            const right = product();
            const by = right.percent ? left.value * right.value : right.value;
            left = { value: op === "+" ? left.value + by : left.value - by };
        }
        return left;
    }
    function product() {
        let left = signed();
        for (;;) {
            const op = t[at];
            if (op === "×" || op === "÷" || op === "mod") {
                at++;
                const right = signed().value;
                if (op !== "×" && right === 0)
                    fail("zero");
                left = { value: op === "×" ? left.value * right : op === "÷" ? left.value / right : left.value % right };
            } else if (starts(op)) {
                left = { value: left.value * signed().value };
            } else {
                return left;
            }
        }
    }
    function signed() {
        if (t[at] === "−" || t[at] === "+") {
            const minus = t[at++] === "−";
            const v = signed();
            return { value: minus ? -v.value : v.value, percent: v.percent };
        }
        return power();
    }
    function power() {
        const base = after();
        if (t[at] !== "^")
            return base;
        at++;
        return { value: Math.pow(base.value, signed().value) };
    }
    function after() {
        let v = { value: atom() };
        for (;;) {
            switch (t[at]) {
            case "²":
                v = { value: v.value * v.value };
                break;
            case "³":
                v = { value: v.value * v.value * v.value };
                break;
            case "!":
                v = { value: factorial(v.value) };
                break;
            case "%":
                v = { value: v.value / 100, percent: true };
                break;
            default:
                return v;
            }
            at++;
        }
    }
    function atom() {
        const s = t[at++];
        if (s === undefined)
            return fail("unfinished");
        if (/^[\d.]/.test(s))
            return parseFloat(s);
        if (s === "π")
            return Math.PI;
        if (s === "e")
            return Math.E;
        if (s === "ans")
            return answer || 0;
        if (s === "√" || FUNCTIONS.indexOf(s) >= 0)
            return call(s, after().value, radians);
        if (s === "(") {
            const v = sum().value;
            // One left open at the end closes itself.
            if (t[at] === ")")
                at++;
            else if (at < t.length)
                fail("wrong");
            return v;
        }
        at--;
        return fail("wrong");
    }
    const v = sum().value;
    if (failed === "" && at < t.length)
        failed = "wrong";
    if (failed !== "")
        return { error: failed };
    return isFinite(v) ? { value: Number(v.toPrecision(13)) } : { error: "wrong" };
}

// A sum with nothing to work out: a number alone.
function plain(text) {
    return /^\s*[-−]?[\d.]*\s*$/.test(text);
}

// Without the spaces at its end (this engine has no trimEnd()).
function bare(text) {
    return text.replace(/\s+$/, "");
}

// The text with `sign` typed at `at`: spaces around what joins two numbers.
function typed(text, at, sign) {
    const before = text.slice(0, at), after = text.slice(at);
    let put = { "*": "×", "/": "÷", "-": "−", ",": "." }[sign] || sign;
    const operator = "+−×÷".indexOf(put) >= 0 || put === "mod";
    if (operator) {
        const last = bare(before).slice(-1);
        // A minus first, or after an open bracket or another operator, is a sign.
        if (put === "−" && (last === "" || last === "(" || "×÷^+".indexOf(last) >= 0))
            return { text: before + put + after, at: at + 1 };
        const joined = bare(bare(before).replace(/(?:[+−×÷]|mod)$/, ""));
        if (joined === "")
            return { text: before + after, at: at };
        put = " " + put + " ";
        return { text: joined + put + after.replace(/^\s+/, ""), at: joined.length + put.length };
    }
    if (FUNCTIONS.indexOf(put) >= 0 || put === "√")
        put += "(";
    if (put === ".") {
        const number = before.match(/[\d.]*$/)[0] + after.match(/^[\d.]*/)[0];
        if (number.indexOf(".") >= 0)
            return { text: text, at: at };
        if (!/\d$/.test(before))
            put = "0.";
    }
    return { text: before + put + after, at: at + put.length };
}

// What Backspace leaves: an operator goes with its spaces, a function whole.
function erased(text, at) {
    const before = text.slice(0, at);
    const cut = before.replace(/(?: (?:[+−×÷]|mod) |(?:asin|acos|atan|sin|cos|tan|log|ln|√)\(|ans|.)$/, "");
    return { text: cut + text.slice(at), at: cut.length };
}

// The number before the cursor with its sign changed.
function negated(text, at) {
    const m = text.slice(0, at).match(/([−]?)([\d.]+|π|e|ans)$/);
    if (!m)
        return { text: text, at: at };
    const start = at - m[0].length;
    // "5 − 3": the minus there joins the two and is not the number's own.
    const own = m[1] !== "" && !/[\d.)πe²³!%]$/.test(text.slice(0, start));
    return own ? { text: text.slice(0, start) + text.slice(start + 1), at: at - 1 } : { text: text.slice(0, start) + "−" + text.slice(start), at: at + 1 };
}
