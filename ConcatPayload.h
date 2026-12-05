#ifndef CONCATPAYLOAD_H
#define CONCATPAYLOAD_H

#include "PayloadCodec.h"

#include <iomanip>
#include <limits>
#include <locale>
#include <sstream>

namespace ConcatPayload {

struct Result {
    QByteArray bytes;
    QString error;
    bool valid() const { return error.isEmpty() && !bytes.isEmpty(); }
};

inline bool literal(QStringView body, const QString &encoding, QByteArray &bytes)
{
    while (!body.isEmpty()) {
        const qsizetype escape = body.indexOf(u'\\');
        if (escape < 0) {
            bytes += PayloadCodec::encodeText(body.toString(), encoding);
            return true;
        }
        bytes += PayloadCodec::encodeText(body.first(escape).toString(), encoding);
        body = body.sliced(escape + 1);
        if (body.isEmpty()) return false;

        static const QString escapes = QStringLiteral("abfnrtv\\\"'?");
        static constexpr char values[] = "\a\b\f\n\r\t\v\\\"'?";
        const QChar kind = body.front();
        const qsizetype index = escapes.indexOf(kind);
        if (index >= 0) {
            bytes.append(values[index]);
            body = body.sliced(1);
            continue;
        }

        const bool hex = kind == 'x';
        const bool unicode = kind == 'u' || kind == 'U';
        const int limit = hex ? 2 : kind == 'u' ? 4 : kind == 'U' ? 8 : 3;
        if (hex || unicode) body = body.sliced(1);
        char32_t value = 0;
        int length = 0;
        const int base = hex || unicode ? 16 : 8;
        while (length < limit && length < body.size()) {
            const int digit = PayloadCodec::hexDigit(body[length]);
            if (digit < 0 || digit >= base) break;
            value = value * base + digit;
            ++length;
        }
        if (!length || (unicode && length != limit)) return false;
        if (unicode) {
            if (value > 0x10ffff || (value >= 0xd800 && value <= 0xdfff)) return false;
            bytes += PayloadCodec::encodeText(QString::fromUcs4(&value, 1), encoding);
        } else {
            if (value > 0xff) return false;
            bytes.append(char(value));
        }
        body = body.sliced(length);
    }
    return true;
}

inline bool writeNumber(std::ostringstream &stream, QStringView token)
{
    static const QRegularExpression integer(QStringLiteral(R"(^([+-]?)(0[xX][0-9a-fA-F]+|0[bB][01]+|0[0-7]*|[1-9][0-9]*)$)"));
    const auto match = integer.matchView(token);
    if (match.hasMatch()) {
        const auto sign = match.capturedView(1);
        auto digits = match.capturedView(2);
        int base = 10;
        if (digits.startsWith(u"0x", Qt::CaseInsensitive)) {
            digits = digits.sliced(2);
            base = 16;
        } else if (digits.startsWith(u"0b", Qt::CaseInsensitive)) {
            digits = digits.sliced(2);
            base = 2;
        } else if (digits.startsWith(u'0')) {
            base = 8;
        }
        bool ok = false;
        if (sign == u"-") {
            const auto value = (u'-' + digits.toString()).toLongLong(&ok, base);
            if (ok) stream << value;
        } else {
            const auto value = digits.toULongLong(&ok, base);
            if (ok) {
                if (value <= std::numeric_limits<qlonglong>::max()) stream << qlonglong(value);
                else stream << value;
            }
        }
        return ok;
    }
    static const QRegularExpression floating(QStringLiteral(R"(^[+-]?(?:[0-9]+\.[0-9]*|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$|^[+-]?[0-9]+[eE][+-]?[0-9]+$)"));
    if (!floating.matchView(token).hasMatch()) return false;
    bool ok = false;
    const double value = token.toDouble(&ok);
    if (ok) stream << value;
    return ok;
}

inline bool writeManipulator(std::ostringstream &stream, QStringView name, QStringView argument,
                             const QString &encoding)
{
    if (!argument.isNull()) {
        argument = argument.trimmed();
        if (name == u"setfill") {
            if (argument.size() < 3 || argument.front() != u'\'' || argument.back() != u'\'') return false;
            QByteArray fill;
            if (!literal(argument.sliced(1, argument.size() - 2), encoding, fill) || fill.size() != 1) return false;
            stream << std::setfill(fill.front());
            return true;
        }
        bool ok = false;
        const int value = argument.toInt(&ok);
        if (!ok || value < 0) return false;
        if (name == u"setw" && value <= 4096) stream << std::setw(value);
        else if (name == u"setprecision" && value <= 100) stream << std::setprecision(value);
        else return false;
        return true;
    }
    static const std::pair<QStringView, std::ios_base &(*)(std::ios_base &)> formats[] = {
        {u"hex", std::hex}, {u"dec", std::dec}, {u"oct", std::oct},
        {u"left", std::left}, {u"right", std::right}, {u"internal", std::internal},
        {u"uppercase", std::uppercase}, {u"nouppercase", std::nouppercase},
        {u"showbase", std::showbase}, {u"noshowbase", std::noshowbase},
        {u"showpos", std::showpos}, {u"noshowpos", std::noshowpos},
        {u"fixed", std::fixed}, {u"scientific", std::scientific}, {u"defaultfloat", std::defaultfloat},
        {u"boolalpha", std::boolalpha}, {u"noboolalpha", std::noboolalpha},
    };
    for (const auto &[keyword, format] : formats) {
        if (name == keyword) { stream << format; return true; }
    }
    if (name == u"endl") stream << std::endl;
    else if (name == u"ends") stream << std::ends;
    else if (name == u"flush") stream << std::flush;
    else if (name == u"true" || name == u"false") stream << (name == u"true");
    else return false;
    return true;
}

inline Result parse(QStringView input, const QString &encoding)
{
    Result result;
    std::ostringstream stream;
    stream.imbue(std::locale::classic());
    auto fail = [&result, &input](const QString &message) {
        result.error = message;
        if (!input.isEmpty())
            result.error += QStringLiteral(" 附近：") + input.left(28);
        return result;
    };
    auto consume = [&input](qsizetype length) { input = input.sliced(length).trimmed(); };
    input = input.trimmed();
    if (input.startsWith(u"std::cout") || input.startsWith(u"cout")) {
        consume(input.startsWith(u"std::") ? 9 : 4);
        if (!input.startsWith(u"<<")) return fail(QStringLiteral("请在 cout 后加 <<。"));
    }
    if (input.startsWith(u"<<")) consume(2);

    while (!input.isEmpty()) {
        const QChar first = input.front();
        if (PayloadCodec::isTextQuote(first) || first == u'\'') {
            const QChar close = first == QChar(0x201c) ? QChar(0x201d) : first;
            const qsizetype end = PayloadCodec::quoteEnd(input, 0, close);
            QByteArray bytes;
            if (end == input.size() || !literal(input.sliced(1, end - 1), encoding, bytes))
                return fail(QStringLiteral("字符串引号或转义符有误。"));
            if (first == u'\'') {
                if (bytes.size() != 1) return fail(QStringLiteral("单引号内需要一个字节。"));
                stream << bytes.front();
            } else stream << bytes.toStdString();
            consume(end + 1);
        } else {
            qsizetype length = 0;
            while (length < input.size() && !input[length].isSpace()
                    && input[length] != u'<' && input[length] != u';' && input[length] != u'(') ++length;
            const auto token = input.first(length);
            if (token.isEmpty()) return fail(QStringLiteral("<< 后需要一个值。"));
            if (token.front().isDigit() || token.front() == u'-' || token.front() == u'+' || token.front() == u'.') {
                if (!writeNumber(stream, token)) return fail(QStringLiteral("数字格式有误。"));
                consume(length);
            } else {
                const auto name = token.startsWith(u"std::") ? token.sliced(5) : token;
                consume(length);
                QStringView argument;
                if (input.startsWith(u'(')) {
                    qsizetype end = 1;
                    while (end < input.size() && input[end] != u')') {
                        if (input[end] == u'\'') end = PayloadCodec::quoteEnd(input, end, u'\'');
                        ++end;
                    }
                    if (end >= input.size()) return fail(QStringLiteral("格式参数缺少右括号。"));
                    argument = input.sliced(1, end - 1);
                    consume(end + 1);
                }
                if (!writeManipulator(stream, name, argument, encoding))
                    return fail(QStringLiteral("JOIN 不支持该名称或参数：") + token.toString());
            }
        }
        if (stream.tellp() > 1024 * 1024) return fail(QStringLiteral("拼接结果超过 1 MiB。"));
        if (input.isEmpty() || input == u";") break;
        if (!input.startsWith(u"<<")) return fail(QStringLiteral("请用 << 连接各部分。"));
        consume(2);
        if (input.isEmpty()) return fail(QStringLiteral("<< 后需要一个值。"));
    }
    result.bytes = QByteArray::fromStdString(stream.str());
    if (result.bytes.isEmpty()) result.error = QStringLiteral("请输入会产生字节的拼接内容。");
    return result;
}

}
#endif
