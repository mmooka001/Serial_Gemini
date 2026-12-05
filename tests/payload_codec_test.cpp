#include "../PayloadCodec.h"
#include "../ChecksumHelper.h"
#include "../ConcatScript.h"
#include <QCoreApplication>
#include <iostream>
#include <cassert>

int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    const QByteArray raw = QByteArray::fromHex("aa5500");
    assert(PayloadCodec::isHex("0xAA 0x55 00"));
    assert(!PayloadCodec::isHex("AT+RST"));
    assert(!PayloadCodec::isHex("A"));
    assert(!PayloadCodec::isHex(QString::fromUtf8("１２")));
    assert(PayloadCodec::decode("AA 55 00", true) == raw);
    const QString spacedHex = QStringLiteral("0xAA 0x55 00\n").repeated(100000);
    assert(PayloadCodec::decode(spacedHex, true) == raw.repeated(100000));
    assert(PayloadCodec::decode("AT+RST", true).isEmpty());
    assert(PayloadCodec::decode("\"AT+RST\"", true) == QByteArray("AT+RST"));
    assert(PayloadCodec::decode("01 \"AT\" 0D", true).toHex() == "0141540d");
    assert(PayloadCodec::decode(QStringLiteral("01 “AT” 0D"), true).toHex() == "0141540d");
    assert(PayloadCodec::decode(QStringLiteral("“A\"\"B”"), true) == QByteArray("A\"\"B"));
    assert(PayloadCodec::decode("AA 55", false) == QByteArray("AA 55"));
    assert(PayloadCodec::decode(QString::fromUtf8("\"你好\""), true).toHex() == "e4bda0e5a5bd");
    const QString chinese = QString::fromUtf8("你好");
    for (const QString &encoding : {QString("GBK"), QString("GB2312")}) {
        assert(PayloadCodec::decode('"' + chinese + '"', true, encoding).toHex() == "c4e3bac3");
        assert(PayloadCodec::decode(chinese, false, encoding).toHex() == "c4e3bac3");
        assert(PayloadCodec::decode("AA 55 00", true, encoding) == raw);
        assert(PayloadCodec::decodeText(QByteArray::fromHex("c4e3bac3"), encoding) == chinese);
        assert(ChecksumHelper::hexChecksumPreview('"' + chinese + '"', true, 2, encoding)
               == ChecksumHelper::calculate(QByteArray::fromHex("c4e3bac3"), ChecksumHelper::Sum8).toHex(' ').toUpper());
    }
    const QString latin = QString::fromUtf8("café");
    assert(PayloadCodec::encodeText(latin, "ISO-8859-1").toHex() == "636166e9");
    assert(PayloadCodec::decodeText(QByteArray::fromHex("636166e9"), "ISO-8859-1") == latin);
    assert(PayloadCodec::encodeText(latin, "ASCII") == "caf?");
    assert(PayloadCodec::encodeText(chinese, "ASCII") == "??");
    for (const QString &encoding : {QString("UTF-8"), QString("GBK"), QString("GB2312")}) {
        const QByteArray bytes = PayloadCodec::encodeText(chinese, encoding);
        for (int split = 1; split < bytes.size(); ++split) {
            PayloadCodec::StreamDecoder decoder;
            decoder.reset(encoding);
            const QString first = decoder.decode(bytes.left(split));
            const QString text = first + decoder.decode(bytes.mid(split));
            assert(text == chinese);
        }
    }
    PayloadCodec::StreamDecoder decoder;
    assert(decoder.decode(QByteArray::fromHex("e4")).isEmpty());
    decoder.reset("UTF-8");
    assert(decoder.decode("OK") == "OK");
    for (int ending = 0; ending <= 3; ++ending) {
        assert(PayloadCodec::frame(raw, true, ending) == raw);
        const QByteArray checksum = ChecksumHelper::calculate(raw, ChecksumHelper::Sum8);
        assert(PayloadCodec::frame(raw, true, ending, checksum) == raw + checksum);
    }
    assert(PayloadCodec::frame(raw + '\n', true, 1) == raw + '\n');
    assert(PayloadCodec::frame("AT", false, 0) == QByteArray("AT"));
    assert(PayloadCodec::frame("AT", false, 1) == QByteArray("AT\n"));
    assert(PayloadCodec::frame("AT", false, 2) == QByteArray("AT\r"));
    assert(PayloadCodec::frame("AT", false, 3) == QByteArray("AT\r\n"));
    const QByteArray utf8 = PayloadCodec::decode("\"AT+RST\"", true);
    assert(ChecksumHelper::hexChecksumPreview("\"AT+RST\"", true, 2)
           == ChecksumHelper::calculate(utf8, ChecksumHelper::Sum8).toHex(' ').toUpper());

    auto join = [](QStringView text, const QString &encoding = QStringLiteral("UTF-8")) {
        return ConcatScript::parse(text, encoding);
    };
    const auto formatted = join(uR"(std::cout << "ID=" << std::uppercase << std::hex << std::setfill('0')
                         << std::setw(4) << 255 << '\r' << std::endl << std::flush;)");
    assert(formatted.valid() && formatted.bytes == QByteArray("ID=00FF\r\n"));
    assert(join(uR"("你好" << std::ends << "\xFF")", QStringLiteral("GBK")).bytes.toHex() == "c4e3bac300ff");
    assert(join(uR"(std::fixed << std::setprecision(2) << 2.5 << std::showpos << 3)").bytes == "2.50+3");
    assert(join(uR"(std::setfill(')') << std::setw(3) << "A<<B" << 0b101 << 010)").bytes == "A<<B58");
    assert(!join(uR"(cout << "A" << std::setw(99999) << 1)").valid());
    assert(!join(uR"(cout << "A" << std::endl <<)").valid());
    assert(!join(uR"(cout << system("cmd"))").valid());
    assert(!join(u"std::flush").valid());
    const auto program = join(uR"(
        #include <stdint.h>
        #include <iomanip>
        using namespace std;
        int main() {
            uint16_t sum = 0;
            const std::string label = "ID";
            for (uint8_t i = 1; i <= 4; ++i) {
                if (i == 3) continue;
                sum += i * 2;
            }
            uint8_t flag = 0xA5;
            if ((flag & 0x80) && sum == 14) {
                cout << label << "=" << hex << uppercase << setw(4) << setfill('0') << sum << endl;
            } else cout << "error";
            cout << flag;
            return 0;
        })");
    if (!program.valid()) std::cerr << program.error.toStdString() << '\n';
    assert(program.valid() && program.bytes == QByteArray("ID=000E\n\xA5"));
    assert(join(uR"(uint8_t n = 255; ++n; cout << static_cast<unsigned>(n) << "(" << std::endl;)").bytes == "0(\n");
    assert(join(uR"(int n = 3; while (n > 0) { cout << n; --n; })").bytes == "321");
    assert(join(uR"(uint32_t n = 0xffffffff; cout << n + 1;)").bytes == "0");
    assert(!join(u"while (true) {}").valid());
    assert(!join(u"uint8_t x = 2; cout << x << missing;").valid());
    assert(!join(u"#include <filesystem>\ncout << 1;").valid());
    std::cout << "Payload bytes, HEX conversion, checksum and line-ending checks passed.\n";
}
