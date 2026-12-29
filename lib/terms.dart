import 'config.dart';

/// Change this together with `terms_version` in the API's config/membership.php
/// whenever the text below changes. Everyone is then asked to agree again.
const termsVersion = '2026-12-29';

const termsDate = 'December 29, 2026';

/// The parts that matter most, shown where people agree.
const termsSummary = [
  'Your scans, PDFs and signatures stay on your phone. We never receive them.',
  'We keep your name, mobile number, email and profile photo for your account.',
  'We record sign-ups and logins: the time, IP address, and which phone and app version you use.',
  'Only ScanDoc admins and moderators can see this, to run the app and stop misuse.',
  'Changing the app, or using Premium without a valid voucher or an ad, can get an account, phone or network blocked.',
];

const List<({String title, List<(String, String)> sections})> termsAndPrivacy = [
  (
    title: 'Terms and Conditions',
    sections: [
      (
        'The agreement',
        'ScanDoc is made and run by $developerName (“we”). By making an account or logging in, you agree to these Terms '
            'and to the Privacy Policy below. If you don’t agree, you can still use the free scanning tools without an account.',
      ),
      (
        'Your account',
        'Give your real first and last name, a mobile number and an email that are yours. Keep your password to yourself; '
            'you are responsible for what happens with your account. If you are under 18, ask a parent or guardian first.',
      ),
      (
        'Premium',
        'Premium starts when you redeem a voucher and lasts for the time on that voucher. It does not renew by itself. '
            'A voucher works for as many accounts as it was made for. Some Premium tools can also be used for one '
            'document by watching an ad.',
      ),
      (
        'What is not allowed',
        '• Changing, copying or taking apart the app, or using a changed copy.\n'
            '• Unlocking Premium without a valid voucher or an ad.\n'
            '• Guessing vouchers or passwords, or using someone else’s account.\n'
            '• Attacking, overloading or trying to break into our server.\n'
            '• Forging documents or signatures, or anything else against the law.',
      ),
      (
        'If the rules are broken',
        'We can end Premium, disable the account, and block the phone or network it was used from. If you think this was '
            'a mistake, contact us and we will look at it again.',
      ),
      (
        'A test version',
        'ScanDoc is a beta. It can have mistakes, change or stop. Your documents are only on your phone and are not backed '
            'up, so export the ones you need. Check every scan before you rely on it. As far as the law allows, we are not '
            'responsible for documents that are lost or read wrongly.',
      ),
    ],
  ),
  (
    title: 'Privacy Policy',
    sections: [
      (
        'What stays on your phone',
        'Your scans, photos, PDFs, the text in them, and your signatures. We don’t receive them and can’t see them.',
      ),
      (
        'What we collect',
        '• Your account: first and last name, mobile number, email, profile photo if you add one, your plan, and the '
            'vouchers you used. Your password is stored scrambled, so nobody can read it.\n'
            '• Every sign-up and login, and failed logins: the date and time, and the IP address.\n'
            '• Your phone: its model, Android version, app version, and an ID made for ScanDoc that recognises the phone '
            'even after installing the app again. Not its phone number, MAC address, contacts or location.\n'
            '• Whether the app is the original one, and how often Premium tools are used, not on what.',
      ),
      (
        'Why',
        'To give you your account and Premium on your phone, to help you when you contact us, to see how many people use '
            'ScanDoc, and to find and stop fake accounts, stolen accounts and unlocking Premium without paying.',
      ),
      (
        'Who can see it',
        'ScanDoc’s admins and moderators, and nobody else at our side. We don’t sell it. These companies handle it for us: '
            'Render (our server), TiDB Cloud (our database), and Google (sends the sign-up code to your email). When you '
            'choose a password, a small part of its scrambled form is checked against known leaks at haveibeenpwned.com; '
            'your password itself is never sent.',
      ),
      (
        'Ads and Google',
        'Ads come from Google AdMob: the ones you choose to watch and, without Premium, one that can show while ScanDoc '
            'opens. For these, Google collects its own information, such as your phone’s advertising ID, your IP address '
            'and what you do with the ad, under its own privacy policy (policies.google.com/privacy). We don’t give it '
            'your account or your documents. Scanning, reading text and QR codes use Google’s tools on your phone.',
      ),
      (
        'How long we keep it',
        'Your account details as long as you have an account. The record of logins and phones for 180 days. Unfinished '
            'sign-ups for about a day.',
      ),
      (
        'Your rights',
        'Under the Data Privacy Act of 2012 you can ask what we have about you, have it corrected or deleted, object to '
            'its use, or take back your consent; without this information we can’t keep an account for you. Contact '
            '$developerName on Facebook: $developerFacebook. You can also complain to the National Privacy Commission '
            '(privacy.gov.ph).',
      ),
    ],
  ),
];
