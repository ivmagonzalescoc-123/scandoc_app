import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scandoc/checks.dart';
import 'package:scandoc/services/countries.dart';
import 'package:scandoc/services/phone.dart';
import 'package:scandoc/widgets/phone_field.dart';

Country _country(String iso) => countries.firstWhere((c) => c.iso == iso);

void main() {
  test('a number is read however it is written', () {
    for (final (text, from, iso, digits) in [
      ('0917 123 4567', 'PH', 'PH', '9171234567'),
      ('917-123-4567', 'PH', 'PH', '9171234567'),
      ('+63 917 123 4567', 'PH', 'PH', '9171234567'),
      ('639171234567', 'PH', 'PH', '9171234567'),
      ('+63 (0)917 123 4567', 'PH', 'PH', '9171234567'),
      ('0063 917 123 4567', 'SG', 'PH', '9171234567'),
      ('+65 8123 4567', 'PH', 'SG', '81234567'),
      ('+1 201 555 0123', 'PH', 'US', '2015550123'),
      ('+44 07400 123456', 'PH', 'GB', '7400123456'),
      // Numbers from India can start with India's own code.
      ('9198765432', 'IN', 'IN', '9198765432'),
      ('919198765432', 'IN', 'IN', '9198765432'),
      // In these countries the 0 or 3 belongs to the number.
      ('+225 01 23 45 67 89', 'PH', 'CI', '0123456789'),
      ('0917 123 4567 89', 'PH', 'PH', '9171234567'),
      ('+', 'PH', 'PH', ''),
      ('', 'PH', 'PH', ''),
    ]) {
      final (country, read) = readPhone(text, _country(from));
      expect((country.iso, read), (iso, digits), reason: text);
    }
  });

  test('every country has a usable length', () {
    expect(countries.map((c) => c.iso).toSet(), hasLength(countries.length));
    for (final c in countries) {
      expect(c.min <= c.max && c.code.length + c.min >= 8 && c.code.length + c.max <= 15, isTrue, reason: c.name);
      expect(c.flag.runes, hasLength(2));
    }
    expect(philippines.problem('9171234567'), isNull);
    expect(philippines.problem('917123456'), isNotNull);
    expect(philippines.problem('2812345678'), isNotNull);
    expect(_country('SG').problem('8123456'), 'Enter all 8 digits after +65.');
  });

  test('other inputs', () {
    for (final good in ['ana@gmail.com', ' ana.cruz+1@mail.deped.gov.ph ', '']) {
      expect(checkEmail(good), isNull, reason: good);
    }
    for (final bad in ['ana', 'ana@', 'ana@gmail', '@gmail.com', 'a b@gmail.com', 'ana@gmail..com', 'ana@gmail.com.']) {
      expect(checkEmail(bad), isNotNull, reason: bad);
    }
    expect(checkLink('https://example.com/a.apk'), isNull);
    expect([checkLink('http://example.com'), checkLink('example.com'), checkLink('https://')], everyElement(isNotNull));
    expect(checkVersion('0.4.1'), isNull);
    expect(checkVersion('v0.4'), isNotNull);
    expect(checkPassword('elevenchars', least: 12), isNotNull);
  });

  testWidgets('typing, correcting and pasting a number', (tester) async {
    final phone = PhoneController();
    addTearDown(phone.dispose);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PhoneField(controller: phone, label: 'Mobile number'))));
    await tester.showKeyboard(find.byType(TextField));

    /// What a keyboard sends for one key at the cursor.
    void type(String key) {
      final at = phone.selection.end;
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: phone.text.replaceRange(at, at, key),
        selection: TextSelection.collapsed(offset: at + key.length),
      ));
    }

    void backspace() {
      final at = phone.selection.end;
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: phone.text.replaceRange(at - 1, at, ''),
        selection: TextSelection.collapsed(offset: at - 1),
      ));
    }

    for (final key in '+6309171234567'.split('')) {
      type(key);
      await tester.pump();
    }
    expect(phone.text, '917 123 4567');
    expect(phone.selection.end, 12);
    expect(phone.number, '+639171234567');

    // An eleventh digit changes nothing, at the end or in the middle.
    type('8');
    await tester.pump();
    expect(phone.text, '917 123 4567');
    phone.selection = const TextSelection.collapsed(offset: 5);
    await tester.pump();
    type('8');
    await tester.pump();
    expect(phone.text, '917 123 4567');

    // Correcting in the middle keeps the cursor there.
    phone.selection = const TextSelection.collapsed(offset: 5);
    await tester.pump();
    backspace();
    await tester.pump();
    expect((phone.text, phone.selection.end), ('917 234 567', 3));
    type('8');
    await tester.pump();
    expect((phone.text, phone.selection.end), ('917 823 4567', 5));

    // Pasting over it, also from another country.
    for (final (pasted, text, code) in [
      ('0918 765 4321', '918 765 4321', '+63'),
      ('09181112222', '918 111 2222', '+63'),
      ('+1 918 111 2222', '918 111 2222', '+1'),
    ]) {
      phone.selection = TextSelection(baseOffset: 0, extentOffset: phone.text.length);
      await tester.pump();
      tester.testTextInput.updateEditingValue(
        TextEditingValue(text: pasted, selection: TextSelection.collapsed(offset: pasted.length)),
      );
      await tester.pump();
      expect(phone.text, text);
      expect(find.text(code), findsOneWidget);
    }
  });
}
