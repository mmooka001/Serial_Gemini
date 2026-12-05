#ifndef CONCATSCRIPT_H
#define CONCATSCRIPT_H

#include "ConcatPayload.h"

#include <QElapsedTimer>
#include <QHash>
#include <algorithm>
#include <cmath>
#include <functional>
#include <iterator>
#include <variant>
#include <vector>

namespace ConcatScript {
namespace detail {

enum class Kind { End, Name, Number, String, Character, Symbol };
struct Token {
    Kind kind = Kind::End;
    QStringView text;
    int line = 1;
};

[[noreturn]] inline void fail(int line, const QString &message)
{
    throw QStringLiteral("第 %1 行：%2").arg(line).arg(message);
}

inline std::vector<Token> tokenize(QStringView source)
{
    static const QRegularExpression word(QStringLiteral(
        R"([A-Za-z_][A-Za-z_0-9]*(?:::[A-Za-z_][A-Za-z_0-9]*)*)"));
    static const QRegularExpression number(QStringLiteral(
        R"((?:0[xX][0-9a-fA-F]+|0[bB][01]+|[0-9]+(?:\.[0-9]*)?(?:[eE][+-]?[0-9]+)?|\.[0-9]+(?:[eE][+-]?[0-9]+)?)(?:[uUlL]+)?)"));
    static const QRegularExpression include(QStringLiteral(
        R"(^#\s*include\s*<(stdint\.h|cstdint|iostream|iomanip|string)>\s*(?://.*)?$)"));
    static const QStringView multi[] = {u"<<=", u">>=", u"<<", u">>", u"++", u"--", u"==", u"!=",
        u"<=", u">=", u"&&", u"||", u"+=", u"-=", u"*=", u"/=", u"%=", u"&=", u"|=", u"^="};

    std::vector<Token> tokens;
    qsizetype at = 0;
    int line = 1;
    while (at < source.size()) {
        const auto rest = source.sliced(at);
        const QChar ch = source[at];
        if (ch.isSpace()) {
            if (ch == u'\n') ++line;
            ++at;
            continue;
        }
        if (rest.startsWith(u"//") || ch == u'#') {
            const qsizetype next = source.indexOf(u'\n', at);
            const auto row = next < 0 ? rest : rest.first(next - at);
            if (ch == u'#' && !include.matchView(row).hasMatch())
                fail(line, QStringLiteral("只能包含内置的标准头文件。"));
            at += row.size();
            continue;
        }
        if (rest.startsWith(u"/*")) {
            const qsizetype end = source.indexOf(u"*/", at + 2);
            if (end < 0) fail(line, QStringLiteral("注释缺少 */。"));
            line += int(source.sliced(at, end + 2 - at).count(u'\n'));
            at = end + 2;
            continue;
        }
        if (tokens.size() >= 10000) fail(line, QStringLiteral("代码过长。"));
        if (PayloadCodec::isTextQuote(ch) || ch == u'\'') {
            const QChar close = ch == QChar(0x201c) ? QChar(0x201d) : ch;
            const qsizetype end = PayloadCodec::quoteEnd(source, at, close);
            if (end == source.size()) fail(line, QStringLiteral("字面量缺少结束引号。"));
            const auto body = source.sliced(at + 1, end - at - 1);
            if (body.contains(u'\n')) fail(line, QStringLiteral("字面量内的换行请写成 \\n。"));
            tokens.push_back({ch == u'\'' ? Kind::Character : Kind::String, body, line});
            at = end + 1;
            continue;
        }
        const bool startsNumber = ch.isDigit() || (ch == u'.' && rest.size() > 1 && rest[1].isDigit());
        if (startsNumber || ch.isLetter() || ch == u'_') {
            const auto match = (startsNumber ? number : word).matchView(rest, 0,
                QRegularExpression::NormalMatch, QRegularExpression::AnchorAtOffsetMatchOption);
            if (!match.hasMatch()) fail(line, QStringLiteral("数字或标识符格式有误。"));
            const auto text = match.capturedView(0);
            if (text.size() > 128) fail(line, QStringLiteral("数字或标识符过长。"));
            tokens.push_back({startsNumber ? Kind::Number : Kind::Name, text, line});
            at += text.size();
            continue;
        }
        QStringView symbol = rest.first(1);
        for (const auto op : multi) {
            if (rest.startsWith(op)) { symbol = rest.first(op.size()); break; }
        }
        if (!QStringView(u"(){};,=+-*/%&|^~!<>").contains(ch))
            fail(line, QStringLiteral("无法识别的符号：") + symbol);
        tokens.push_back({Kind::Symbol, symbol, line});
        at += symbol.size();
    }
    tokens.push_back({Kind::End, {}, line});
    return tokens;
}

struct Number {
    quint64 bits = 0;
    bool isUnsigned = false;
    bool character = false;
    int width = 32;
};
using Value = std::variant<Number, double, bool, QByteArray>;

enum class Type { Unknown, Auto, Bool, Char, Int8, UInt8, Int16, UInt16,
                  Int32, UInt32, Int64, UInt64, Double, String };

inline QStringView stdName(QStringView name)
{
    return name.startsWith(u"std::") ? name.sliced(5) : name;
}

inline Type valueType(QStringView name)
{
    static const std::pair<QStringView, Type> types[] = {
        {u"auto", Type::Auto}, {u"bool", Type::Bool}, {u"char", Type::Char},
        {u"int8_t", Type::Int8}, {u"uint8_t", Type::UInt8},
        {u"int16_t", Type::Int16}, {u"uint16_t", Type::UInt16},
        {u"int32_t", Type::Int32}, {u"uint32_t", Type::UInt32},
        {u"int64_t", Type::Int64}, {u"uint64_t", Type::UInt64},
        {u"int", Type::Int32}, {u"unsigned", Type::UInt32}, {u"short", Type::Int16},
        {u"long", Type::Int32}, {u"float", Type::Double}, {u"double", Type::Double},
        {u"string", Type::String}, {u"size_t", Type::UInt64}
    };
    name = stdName(name);
    for (const auto &[keyword, type] : types)
        if (keyword == name) return type;
    return Type::Unknown;
}

inline Number integer(const Value &value, int line)
{
    if (const auto *number = std::get_if<Number>(&value)) return *number;
    if (const auto *boolean = std::get_if<bool>(&value)) return {quint64(*boolean)};
    fail(line, QStringLiteral("这里需要整数。"));
}

inline Number arithmeticValue(quint64 bits, bool isUnsigned, int width)
{
    if (width == 32)
        bits = isUnsigned ? quint64(quint32(bits)) : quint64(qint32(bits));
    return {bits, isUnsigned, false, width};
}

inline Number promote(Number number)
{
    return number.width < 32 ? arithmeticValue(number.bits, false, 32) : number;
}

inline double decimal(const Value &value, int line)
{
    if (const auto *real = std::get_if<double>(&value)) return *real;
    const auto number = integer(value, line);
    return number.isUnsigned ? double(number.bits) : double(qint64(number.bits));
}

inline bool truth(const Value &value, int line)
{
    if (const auto *number = std::get_if<Number>(&value)) return number->bits != 0;
    return decimal(value, line) != 0;
}

inline Value cast(Value value, Type type, int line)
{
    if (type == Type::Auto) return value;
    if (type == Type::String) {
        if (!std::holds_alternative<QByteArray>(value)) fail(line, QStringLiteral("这里需要字符串。"));
        return value;
    }
    if (type == Type::Bool) return truth(value, line);
    if (type == Type::Double) return decimal(value, line);

    quint64 n = 0;
    if (const auto *real = std::get_if<double>(&value)) {
        if (!std::isfinite(*real) || *real >= 0x1p63 || *real < -0x1p63)
            fail(line, QStringLiteral("浮点值超出整数转换范围。"));
        n = quint64(qint64(*real));
    } else n = integer(value, line).bits;
    switch (type) {
    case Type::Char:
    case Type::Int8: return Number{quint64(qint8(n)), false, true, 8};
    case Type::UInt8: return Number{quint8(n), true, true, 8};
    case Type::Int16: return Number{quint64(qint16(n)), false, false, 16};
    case Type::UInt16: return Number{quint16(n), true, false, 16};
    case Type::Int32: return Number{quint64(qint32(n)), false, false, 32};
    case Type::UInt32: return Number{quint32(n), true, false, 32};
    case Type::Int64: return Number{n, false, false, 64};
    case Type::UInt64: return Number{n, true, false, 64};
    default: fail(line, QStringLiteral("未知变量类型。"));
    }
}

inline Value numberLiteral(Token token)
{
    auto text = token.text;
    const bool hex = text.startsWith(u"0x", Qt::CaseInsensitive);
    const bool binary = text.startsWith(u"0b", Qt::CaseInsensitive);
    bool unsignedSuffix = false;
    int longSuffixes = 0;
    while (!text.isEmpty() && QStringView(u"uUlL").contains(text.back())) {
        if (text.back().toLower() == u'u') {
            if (unsignedSuffix) fail(token.line, QStringLiteral("数字后缀有误。"));
            unsignedSuffix = true;
        } else if (++longSuffixes > 2) fail(token.line, QStringLiteral("数字后缀有误。"));
        text.chop(1);
    }
    bool ok = false;
    if (!hex && !binary && (text.contains(u'.') || text.contains(u'e', Qt::CaseInsensitive))) {
        const auto value = text.toDouble(&ok);
        if (ok) return value;
    } else {
        const auto digits = hex || binary ? text.sliced(2) : text;
        const int base = hex ? 16 : binary ? 2 : text.startsWith(u'0') ? 8 : 10;
        const quint64 value = digits.toULongLong(&ok, base);
        if (ok) {
            if (longSuffixes < 2 && !unsignedSuffix && value <= quint32(std::numeric_limits<qint32>::max()))
                return arithmeticValue(value, false, 32);
            if (longSuffixes < 2 && (unsignedSuffix || base != 10) && value <= std::numeric_limits<quint32>::max())
                return arithmeticValue(value, true, 32);
            return arithmeticValue(value, unsignedSuffix || value > quint64(std::numeric_limits<qint64>::max()), 64);
        }
    }
    fail(token.line, QStringLiteral("数字格式或范围有误。"));
}

inline Value operate(QStringView op, const Value &left, const Value &right, int line)
{
    if (const auto *lhs = std::get_if<QByteArray>(&left)) {
        const auto *rhs = std::get_if<QByteArray>(&right);
        if (!rhs) fail(line, QStringLiteral("字符串只能与字符串比较或拼接。"));
        if (op == u"+") {
            if (lhs->size() + rhs->size() > 1024 * 1024) fail(line, QStringLiteral("字符串超过 1 MiB。"));
            return *lhs + *rhs;
        }
        if (op == u"==") return *lhs == *rhs;
        if (op == u"!=") return *lhs != *rhs;
        fail(line, QStringLiteral("字符串不支持此运算。"));
    }
    if (std::holds_alternative<double>(left) || std::holds_alternative<double>(right)) {
        const double a = decimal(left, line), b = decimal(right, line);
        if (op == u"+") return a + b;
        if (op == u"-") return a - b;
        if (op == u"*") return a * b;
        if (op == u"/") {
            if (b == 0) fail(line, QStringLiteral("不能除以零。"));
            return a / b;
        }
        if (op == u"==") return a == b;
        if (op == u"!=") return a != b;
        if (op == u"<") return a < b;
        if (op == u"<=") return a <= b;
        if (op == u">") return a > b;
        if (op == u">=") return a >= b;
        fail(line, QStringLiteral("浮点数不支持此运算。"));
    }

    const auto lhs = promote(integer(left, line)), rhs = promote(integer(right, line));
    if (op == u"<<" || op == u">>") {
        if (rhs.bits >= quint64(lhs.width)) fail(line, QStringLiteral("移位位数超出范围。"));
        const auto bits = op == u"<<" ? lhs.bits << rhs.bits
            : lhs.isUnsigned ? lhs.bits >> rhs.bits : quint64(qint64(lhs.bits) >> rhs.bits);
        return arithmeticValue(bits, lhs.isUnsigned, lhs.width);
    }
    const int width = qMax(lhs.width, rhs.width);
    const bool uns = (lhs.isUnsigned && lhs.width >= rhs.width) || (rhs.isUnsigned && rhs.width >= lhs.width);
    const quint64 a = arithmeticValue(lhs.bits, uns, width).bits;
    const quint64 b = arithmeticValue(rhs.bits, uns, width).bits;
    const qint64 sa = qint64(a), sb = qint64(b);
    if (op == u"+") return arithmeticValue(a + b, uns, width);
    if (op == u"-") return arithmeticValue(a - b, uns, width);
    if (op == u"*") return arithmeticValue(a * b, uns, width);
    if (op == u"&") return arithmeticValue(a & b, uns, width);
    if (op == u"|") return arithmeticValue(a | b, uns, width);
    if (op == u"^") return arithmeticValue(a ^ b, uns, width);
    if (op == u"==") return a == b;
    if (op == u"!=") return a != b;
    if (op == u"<") return uns ? a < b : sa < sb;
    if (op == u"<=") return uns ? a <= b : sa <= sb;
    if (op == u">") return uns ? a > b : sa > sb;
    if (op == u">=") return uns ? a >= b : sa >= sb;
    if (op == u"/" || op == u"%") {
        if (b == 0) fail(line, QStringLiteral("不能除以零。"));
        if (!uns && sa == std::numeric_limits<qint64>::min() && sb == -1)
            fail(line, QStringLiteral("整数除法超出范围。"));
        if (op == u"/") return arithmeticValue(uns ? a / b : quint64(sa / sb), uns, width);
        return arithmeticValue(uns ? a % b : quint64(sa % sb), uns, width);
    }
    fail(line, QStringLiteral("不支持的运算。"));
}

struct Variable {
    Type type;
    bool immutable;
    Value value;
};

struct Runtime {
    std::vector<QHash<QString, Variable>> scopes{1};
    std::ostringstream stream;
    QElapsedTimer clock;
    int remaining = 20000;

    void step(int line)
    {
        if (--remaining < 0) fail(line, QStringLiteral("执行步数超过 20000，请检查循环条件。"));
        if ((remaining & 63) == 0 && clock.elapsed() > 100)
            fail(line, QStringLiteral("代码执行超时。"));
    }
    Variable &lookup(const QString &name, int line)
    {
        for (auto scope = scopes.rbegin(); scope != scopes.rend(); ++scope) {
            const auto variable = scope->find(name);
            if (variable != scope->end()) return variable.value();
        }
        fail(line, QStringLiteral("变量尚未定义：") + name);
    }
    void write(const Value &value, int line)
    {
        if (const auto *n = std::get_if<Number>(&value)) {
            if (n->character) stream << char(n->bits);
            else if (n->isUnsigned) stream << n->bits;
            else if (qint64(n->bits) >= std::numeric_limits<int>::min() && qint64(n->bits) <= std::numeric_limits<int>::max())
                stream << int(n->bits);
            else stream << qint64(n->bits);
        } else if (const auto *bytes = std::get_if<QByteArray>(&value)) {
            stream << bytes->toStdString();
        } else if (const auto *real = std::get_if<double>(&value)) {
            stream << *real;
        } else stream << std::get<bool>(value);
        checkOutput(line);
    }
    void checkOutput(int line)
    {
        if (stream.tellp() > 1024 * 1024) fail(line, QStringLiteral("输出超过 1 MiB。"));
    }
};

enum class Flow { Next, Break, Continue, Return };
using Expr = std::function<Value(Runtime &)>;
using Statement = std::function<Flow(Runtime &)>;

class Program {
public:
    Program(std::vector<Token> tokens, const QString &encoding)
        : m_tokens(std::move(tokens)), m_encoding(encoding) {}

    Statement compile()
    {
        std::vector<Statement> statements;
        while (m_tokens[m_at].kind != Kind::End) {
            if (peek().text == u"int" && m_tokens[m_at + 1].text == u"main") {
                m_at += 2;
                expect(u"(");
                take(u"void");
                expect(u")");
                expect(u"{");
                statements.push_back(block());
                if (peek().kind != Kind::End) fail(peek().line, QStringLiteral("main 函数后仍有代码。"));
                break;
            }
            statements.push_back(statement());
        }
        return sequence(std::move(statements));
    }

private:
    struct Depth {
        int &level;
        Depth(int &depth, int line) : level(depth) {
            if (++level > 64) fail(line, QStringLiteral("代码嵌套过深。"));
        }
        ~Depth() { --level; }
    };

    Token peek() const { return m_tokens[m_at]; }
    Token advance() {
        const auto token = peek();
        if (token.kind != Kind::End) ++m_at;
        return token;
    }
    bool take(QStringView symbol) {
        const auto token = peek();
        if ((token.kind != Kind::Symbol && token.kind != Kind::Name) || token.text != symbol) return false;
        ++m_at;
        return true;
    }
    void expect(QStringView symbol) {
        if (!take(symbol)) fail(peek().line, QStringLiteral("需要 ") + symbol);
    }
    QString variableName() {
        const auto token = advance();
        if (token.kind != Kind::Name || token.text.contains(u"::") || valueType(token.text) != Type::Unknown)
            fail(token.line, QStringLiteral("需要变量名。"));
        return token.text.toString();
    }
    Type readType() {
        const auto type = advance();
        if (type.text == u"unsigned" || type.text == u"signed") {
            const bool uns = type.text == u"unsigned";
            if (take(u"char")) return uns ? Type::UInt8 : Type::Int8;
            if (take(u"short")) { take(u"int"); return uns ? Type::UInt16 : Type::Int16; }
            if (take(u"long")) {
                const bool twice = take(u"long");
                take(u"int");
                return twice ? (uns ? Type::UInt64 : Type::Int64) : (uns ? Type::UInt32 : Type::Int32);
            }
            take(u"int");
            return uns ? Type::UInt32 : Type::Int32;
        }
        if (type.text == u"long" && take(u"long")) { take(u"int"); return Type::Int64; }
        if (type.text == u"short" || type.text == u"long") take(u"int");
        const auto result = valueType(type.text);
        if (result == Type::Unknown) fail(type.line, QStringLiteral("不支持此变量类型。"));
        return result;
    }

    static Statement sequence(std::vector<Statement> statements) {
        return [statements = std::move(statements)](Runtime &runtime) {
            for (const auto &execute : statements) {
                const auto flow = execute(runtime);
                if (flow != Flow::Next) return flow;
            }
            return Flow::Next;
        };
    }
    static Statement scoped(Statement body) {
        return [body = std::move(body)](Runtime &runtime) {
            runtime.scopes.emplace_back();
            const Flow flow = body(runtime);
            runtime.scopes.pop_back();
            return flow;
        };
    }
    Statement block() {
        std::vector<Statement> statements;
        while (!take(u"}")) {
            if (peek().kind == Kind::End) fail(peek().line, QStringLiteral("代码块缺少 }。"));
            statements.push_back(statement());
        }
        return scoped(sequence(std::move(statements)));
    }
    Statement statement() {
        const int line = peek().line;
        Depth depth(m_depth, line);
        if (take(u"{")) return block();
        if (take(u";")) return [](Runtime &) { return Flow::Next; };
        if (take(u"using")) {
            expect(u"namespace");
            expect(u"std");
            expect(u";");
            return [](Runtime &) { return Flow::Next; };
        }
        if (take(u"break") || take(u"continue")) {
            const auto flow = m_tokens[m_at - 1].text == u"break" ? Flow::Break : Flow::Continue;
            if (!m_loopDepth) fail(line, QStringLiteral("只能在循环内使用 break 或 continue。"));
            expect(u";");
            return [flow](Runtime &) { return flow; };
        }
        if (take(u"return")) {
            Expr value;
            if (!take(u";")) {
                value = expression();
                expect(u";");
            }
            return [value = std::move(value), line](Runtime &runtime) {
                runtime.step(line);
                if (value) value(runtime);
                return Flow::Return;
            };
        }
        if (take(u"if")) {
            expect(u"(");
            auto condition = expression();
            expect(u")");
            auto yes = scoped(statement());
            Statement no;
            if (take(u"else")) no = scoped(statement());
            return [condition = std::move(condition), yes = std::move(yes), no = std::move(no), line](Runtime &runtime) {
                runtime.step(line);
                if (truth(condition(runtime), line)) return yes(runtime);
                return no ? no(runtime) : Flow::Next;
            };
        }
        if (take(u"while")) {
            expect(u"(");
            auto condition = expression();
            expect(u")");
            return loop({}, std::move(condition), {}, line);
        }
        if (take(u"for")) {
            expect(u"(");
            Statement initial, increment;
            Expr condition;
            if (!take(u";")) { initial = simple(); expect(u";"); }
            if (!take(u";")) { condition = expression(); expect(u";"); }
            if (!take(u")")) { increment = simple(); expect(u")"); }
            return loop(std::move(initial), std::move(condition), std::move(increment), line);
        }
        const bool isOutput = stdName(peek().text) == u"cout";
        auto execute = isOutput ? output() : simple();
        if (!isOutput || peek().kind != Kind::End) expect(u";");
        return execute;
    }
    Statement loop(Statement initial, Expr condition, Statement increment, int line) {
        ++m_loopDepth;
        auto body = scoped(statement());
        --m_loopDepth;
        return scoped([initial = std::move(initial), condition = std::move(condition), increment = std::move(increment),
                       body = std::move(body), line](Runtime &runtime) {
            if (initial) initial(runtime);
            while (true) {
                runtime.step(line);
                if (condition && !truth(condition(runtime), line)) break;
                const Flow flow = body(runtime);
                if (flow == Flow::Break) break;
                if (flow == Flow::Return) return flow;
                if (increment) increment(runtime);
            }
            return Flow::Next;
        });
    }
    Statement simple() {
        const int line = peek().line;
        if (peek().text == u"const" || peek().text == u"signed" || valueType(peek().text) != Type::Unknown)
            return declaration();

        const bool prefix = peek().text == u"++" || peek().text == u"--";
        Token operation;
        if (prefix) operation = advance();
        const auto name = variableName();
        if (!prefix) operation = advance();
        const auto op = operation.text;
        const bool increment = op == u"++" || op == u"--";
        static const QStringView assignmentOps[] = {u"=", u"+=", u"-=", u"*=", u"/=", u"%=",
            u"&=", u"|=", u"^=", u"<<=", u">>="};
        if (!increment && std::find(std::begin(assignmentOps), std::end(assignmentOps), op) == std::end(assignmentOps))
            fail(operation.line, QStringLiteral("需要赋值或 ++、--。"));
        Expr value;
        if (!increment) value = expression();
        return [name, op, value = std::move(value), line](Runtime &runtime) {
            runtime.step(line);
            auto &variable = runtime.lookup(name, line);
            if (variable.immutable) fail(line, QStringLiteral("不能修改常量：") + name);
            const Value result = op == u"=" ? value(runtime)
                : op == u"++" ? operate(u"+", variable.value, Number{1}, line)
                : op == u"--" ? operate(u"-", variable.value, Number{1}, line)
                : operate(op.first(op.size() - 1), variable.value, value(runtime), line);
            variable.value = cast(result, variable.type, line);
            return Flow::Next;
        };
    }
    Statement declaration() {
        const int line = peek().line;
        const bool immutable = take(u"const");
        const auto type = readType();
        struct Binding { QString name; Expr value; };
        std::vector<Binding> bindings;
        do {
            auto name = variableName();
            Expr initial;
            if (take(u"=")) initial = expression();
            else if (take(u"{")) {
                if (!take(u"}")) { initial = expression(); expect(u"}"); }
            }
            if (!initial && (type == Type::Auto || immutable))
                fail(line, QStringLiteral("auto 和 const 声明需要初始值。"));
            bindings.push_back({std::move(name), std::move(initial)});
        } while (take(u","));
        return [bindings = std::move(bindings), type, immutable, line](Runtime &runtime) {
            for (const auto &binding : bindings) {
                runtime.step(line);
                if (runtime.scopes.back().contains(binding.name))
                    fail(line, QStringLiteral("变量重复定义：") + binding.name);
                Value value = binding.value ? binding.value(runtime)
                    : type == Type::String ? Value(QByteArray()) : Value(Number{});
                Type resolved = type;
                if (resolved == Type::Auto) {
                    if (const auto *n = std::get_if<Number>(&value)) {
                        if (n->width == 8) resolved = n->isUnsigned ? Type::UInt8 : Type::Int8;
                        else if (n->width == 16) resolved = n->isUnsigned ? Type::UInt16 : Type::Int16;
                        else if (n->width == 32) resolved = n->isUnsigned ? Type::UInt32 : Type::Int32;
                        else resolved = n->isUnsigned ? Type::UInt64 : Type::Int64;
                    }
                    else if (std::holds_alternative<bool>(value)) resolved = Type::Bool;
                    else if (std::holds_alternative<double>(value)) resolved = Type::Double;
                    else resolved = Type::String;
                }
                runtime.scopes.back().insert(binding.name, Variable{resolved, immutable, cast(std::move(value), resolved, line)});
            }
            return Flow::Next;
        };
    }
    Statement output() {
        const int line = advance().line;
        std::vector<Statement> segments;
        expect(u"<<");
        do {
            const auto name = stdName(peek().text);
            if ((name == u"setw" || name == u"setfill" || name == u"setprecision") && peek().kind == Kind::Name) {
                advance();
                expect(u"(");
                auto argument = expression();
                expect(u")");
                segments.push_back([name, argument = std::move(argument), line](Runtime &runtime) {
                    runtime.step(line);
                    const auto n = integer(argument(runtime), line);
                    if (name == u"setfill") {
                        if (!n.character) fail(line, QStringLiteral("setfill 需要一个字符。"));
                        runtime.stream << std::setfill(char(n.bits));
                    } else {
                        const auto setting = QString::number(n.bits);
                        if (!ConcatPayload::writeManipulator(runtime.stream, name, setting, QString()))
                            fail(line, QStringLiteral("格式参数超出范围。"));
                    }
                    return Flow::Next;
                });
            } else if (peek().kind == Kind::Name && isStreamManipulator(name)) {
                advance();
                segments.push_back([name, line](Runtime &runtime) {
                    runtime.step(line);
                    ConcatPayload::writeManipulator(runtime.stream, name, {}, QString());
                    runtime.checkOutput(line);
                    return Flow::Next;
                });
            } else {
                auto value = expression(true);
                segments.push_back([value = std::move(value), line](Runtime &runtime) {
                    runtime.step(line);
                    runtime.write(value(runtime), line);
                    return Flow::Next;
                });
            }
        } while (take(u"<<"));
        return sequence(std::move(segments));
    }
    static bool isStreamManipulator(QStringView name) {
        static const QStringView known[] = {u"hex", u"dec", u"oct", u"left", u"right", u"internal",
            u"uppercase", u"nouppercase", u"showbase", u"noshowbase", u"showpos", u"noshowpos",
            u"fixed", u"scientific", u"defaultfloat", u"boolalpha", u"noboolalpha", u"endl", u"ends", u"flush"};
        for (const auto keyword : known)
            if (name == keyword) return true;
        return false;
    }
    static int precedence(QStringView op) {
        if (op == u"||") return 1;
        if (op == u"&&") return 2;
        if (op == u"|") return 3;
        if (op == u"^") return 4;
        if (op == u"&") return 5;
        if (op == u"==" || op == u"!=") return 6;
        if (op == u"<" || op == u"<=" || op == u">" || op == u">=") return 7;
        if (op == u"<<" || op == u">>") return 8;
        if (op == u"+" || op == u"-") return 9;
        if (op == u"*" || op == u"/" || op == u"%") return 10;
        return 0;
    }
    Expr expression(bool stream = false, int minimum = 1) {
        Depth depth(m_depth, peek().line);
        auto left = unary();
        for (int terms = 0; ; ++terms) {
            if (peek().kind != Kind::Symbol) return left;
            const auto op = peek().text;
            const int priority = precedence(op);
            if (priority < minimum || (stream && op == u"<<")) return left;
            const int line = advance().line;
            if (terms >= 48) fail(line, QStringLiteral("表达式过长。"));
            auto right = expression(stream, priority + 1);
            left = [left = std::move(left), right = std::move(right), op, line](Runtime &runtime) -> Value {
                runtime.step(line);
                const auto a = left(runtime);
                if (op == u"&&") return truth(a, line) && truth(right(runtime), line);
                if (op == u"||") return truth(a, line) || truth(right(runtime), line);
                return operate(op, a, right(runtime), line);
            };
        }
    }
    Expr unary() {
        const auto token = peek();
        Depth depth(m_depth, token.line);
        const auto op = token.text;
        if (token.kind == Kind::Symbol && (op == u"-" || op == u"+" || op == u"!" || op == u"~")) {
            advance();
            auto child = unary();
            return [child = std::move(child), op, line = token.line](Runtime &runtime) -> Value {
                const Value value = child(runtime);
                if (op == u"!") return !truth(value, line);
                if (const auto *real = std::get_if<double>(&value)) {
                    if (op == u"-") return -*real;
                    if (op == u"+") return *real;
                }
                const auto number = promote(integer(value, line));
                if (op == u"-") return arithmeticValue(quint64(0) - number.bits, number.isUnsigned, number.width);
                if (op == u"~") return arithmeticValue(~number.bits, number.isUnsigned, number.width);
                return number;
            };
        }
        if (take(u"(")) {
            auto child = expression();
            expect(u")");
            return child;
        }
        if (token.kind == Kind::Name && (op == u"static_cast" || valueType(op) != Type::Unknown)) {
            Type type;
            if (take(u"static_cast")) { expect(u"<"); type = readType(); expect(u">"); }
            else type = readType();
            expect(u"(");
            auto child = expression();
            expect(u")");
            return [child = std::move(child), type, line = token.line](Runtime &runtime) {
                return cast(child(runtime), type, line);
            };
        }
        advance();
        if (token.kind == Kind::Number) {
            const auto value = numberLiteral(token);
            return [value](Runtime &) { return value; };
        }
        if (token.kind == Kind::String || token.kind == Kind::Character) {
            QByteArray bytes;
            if (!ConcatPayload::literal(token.text, m_encoding, bytes))
                fail(token.line, QStringLiteral("字面量的转义符有误。"));
            if (token.kind == Kind::Character) {
                if (bytes.size() != 1) fail(token.line, QStringLiteral("单引号内需要一个字节。"));
                const Number value{quint64(qint8(bytes.front())), false, true, 8};
                return [value](Runtime &) -> Value { return value; };
            }
            return [bytes](Runtime &) -> Value { return bytes; };
        }
        if (op == u"true" || op == u"false") {
            return [value = op == u"true"](Runtime &) -> Value { return value; };
        }
        if (token.kind == Kind::Name) {
            return [name = op.toString(), line = token.line](Runtime &runtime) {
                return runtime.lookup(name, line).value;
            };
        }
        fail(token.line, QStringLiteral("这里需要变量或字面量。"));
    }

    std::vector<Token> m_tokens;
    const QString &m_encoding;
    size_t m_at = 0;
    int m_depth = 0;
    int m_loopDepth = 0;
};

}

inline ConcatPayload::Result parse(QStringView source, const QString &encoding)
{
    try {
        if (source.size() > 1024 * 1024)
            return {{}, QStringLiteral("输入超过 1 MiB。")};
        auto tokens = detail::tokenize(source);
        const auto token = tokens.front();
        const auto first = token.text;
        if ((token.kind != detail::Kind::Name && token.kind != detail::Kind::Symbol) ||
            (detail::valueType(first) == detail::Type::Unknown &&
            detail::stdName(first) != u"cout" && first != u"{" && first != u"using" &&
            first != u"const" && first != u"signed" && first != u"if" && first != u"while" && first != u"for"))
            return ConcatPayload::parse(source, encoding);
        const auto execute = detail::Program(std::move(tokens), encoding).compile();
        detail::Runtime runtime;
        runtime.stream.imbue(std::locale::classic());
        runtime.clock.start();
        execute(runtime);
        auto bytes = QByteArray::fromStdString(runtime.stream.str());
        if (bytes.isEmpty()) return {{}, QStringLiteral("cout 没有产生可发送的字节。")};
        return {std::move(bytes), {}};
    } catch (const QString &error) {
        return {{}, error};
    }
}

}
#endif
