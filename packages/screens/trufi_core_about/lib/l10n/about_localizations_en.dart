// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'about_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AboutLocalizationsEn extends AboutLocalizations {
  AboutLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get aboutCollapseContent =>
      'Trufi Association is an international NGO that promotes easier access to public transport. Our apps help everyone find the best way to get from point A to point B within their cities.\n\nIn many cities there are no official maps, routes, apps or timetables. So we compile the available information, and sometimes even map routes from scratch working with local people who know the city.  An easy-to-use transportation system contributes to greater sustainability, cleaner air and a better quality of life.';

  @override
  String get aboutCollapseContentFoot =>
      'We need mappers, developers, planners, testers, and many other hands.';

  @override
  String get aboutCollapseTitle => 'More About Trufi Association';

  @override
  String get aboutContact => 'Contact';

  @override
  String aboutContent(String appName, String city) {
    return 'Need to go somewhere and don\'t know which bus or route to take?\n$appName makes it easy!\n\nTrufi Association is an international team of volunteers. We love public transportation, that\'s why we developed this application to make getting around easy. Our goal is to provide you with a practical tool that allows you to navigate with confidence.\n\nWe are committed to the continuous improvement of $appName to offer you more and more accurate and useful information. We know that the transportation system in $city undergoes changes due to different reasons, so it is possible that some routes are not completely up to date.\n\nTo make $appName an effective tool, we rely on the collaboration of our users. If you are aware of changes in some routes or stops, we encourage you to share this information with us. Your contribution will not only help keep the app up to date, but will also benefit other users who rely on $appName.\n\nThank you for choosing $appName to move around $city, we hope you enjoy your experience with us!';
  }

  @override
  String get aboutLicenses => 'Licenses';

  @override
  String get aboutOpenSource =>
      'This app is released as open source on GitHub. Feel free to contribute to the code, or bring an app to your own city.';

  @override
  String get aboutOpenSourceTitle => 'Open Source';

  @override
  String get aboutSendFeedback => 'Send us feedback';

  @override
  String get aboutSupportSendFeedback => 'Send feedback';

  @override
  String get aboutSupportTitle => 'Contact us';

  @override
  String get menuAbout => 'About us';

  @override
  String get menuSupport => 'Support';

  @override
  String tagline(String city) {
    return 'Public transportation in $city';
  }

  @override
  String get trufiWebsite => 'Trufi Association Website';

  @override
  String version(String version) {
    return 'Version $version';
  }

  @override
  String get volunteerTrufi => 'Volunteer For Trufi';
}
