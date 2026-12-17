// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'about_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AboutLocalizationsEs extends AboutLocalizations {
  AboutLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get aboutCollapseContent =>
      'Trufi Association es una ONG internacional que promueve un acceso más fácil al transporte público. Nuestras aplicaciones ayudan a que todos puedan encontrar la mejor manera de ir de un punto A a un punto B dentro de sus ciudades.\n\nEn muchas ciudades no existen mapas, aplicaciones ni horarios oficiales. Nosotros nos encargamos de completarlos, y a veces incluso trazamos rutas desde cero. Un sistema de transporte bien diseñado contribuye a una mayor sostenibilidad, un aire más limpio y una mejor calidad de vida.';

  @override
  String get aboutCollapseContentFoot =>
      'Forma parte de nuestro equipo de voluntarios. Necesitamos mapeadores, desarrolladores, planificadores, testers y otras manos más.';

  @override
  String get aboutCollapseTitle => 'Más sobre Trufi Association';

  @override
  String get aboutContact => 'Contacto';

  @override
  String aboutContent(String appName, String city) {
    return '¿Necesitas ir a algún lado y no sabes qué bus o combi tomar?\n¡Con $appName es más fácil!\n\nTrufi Association es un equipo internacional de voluntarios. Amamos el transporte público, por eso desarrollamos esta aplicación para que movilizarte sea fácil. Nuestro objetivo es brindarte una herramienta práctica que te permita navegar con confianza.\n\nEstamos comprometidos con la mejora continua de $appName para ofrecerte información cada vez más precisa y útil. Sabemos que el sistema de transporte en $city experimenta cambios debido a diversas razones, por ello es posible que algunas rutas no estén completamente actualizadas.\n\nPara hacer de $appName una herramienta aún más efectiva, confiamos en la colaboración de nuestros usuarios. Si conoces cambios en algunas rutas o paradas, te animamos a compartir esta información con nosotros. Tu contribución no solo ayudará a mantener la aplicación al día, sino que también beneficiará a otros usuarios que confían en $appName.\n\nGracias por elegir $appName para moverte en $city. ¡Esperamos que disfrutes la experiencia con nosotros!';
  }

  @override
  String get aboutLicenses => 'Licencias';

  @override
  String get aboutOpenSource =>
      'Esta aplicación está publicada como código abierto en GitHub. Siéntase libre de contribuir o utilizarlo para su propia ciudad.';

  @override
  String get aboutOpenSourceTitle => 'Código abierto';

  @override
  String get aboutSendFeedback => 'Envíanos tus comentarios';

  @override
  String get aboutSupportSendFeedback => 'Enviar comentarios';

  @override
  String get aboutSupportTitle => 'Contáctanos';

  @override
  String get menuAbout => 'Sobre nosotros';

  @override
  String get menuSupport => 'Soporte';

  @override
  String tagline(String city) {
    return 'Transporte público en $city';
  }

  @override
  String get trufiWebsite => 'Sitio web de Trufi Association';

  @override
  String version(String version) {
    return 'Versión $version';
  }

  @override
  String get volunteerTrufi => 'Voluntariados para Trufi';
}
