import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Sierra Leone number in the international digits-only form WhatsApp uses
/// (23276123456), or null when it can't be read.
String? whatsAppNumber(String? phone) {
  var d = (phone ?? '').replaceAll(RegExp(r'[^0-9]'), '');
  if (d.startsWith('232')) d = d.substring(3);
  if (d.startsWith('0')) d = d.substring(1);
  return RegExp(r'^[0-9]{8}$').hasMatch(d) ? '232$d' : null;
}

/// Opens a WhatsApp chat with a prefilled message.
Future<void> openWhatsApp(BuildContext context, String phone, String message) async {
  final number = whatsAppNumber(phone);
  final messenger = ScaffoldMessenger.of(context);
  if (number == null) {
    messenger.showSnackBar(const SnackBar(content: Text('This WhatsApp number is not valid.')));
    return;
  }
  final uri = Uri.parse('https://wa.me/$number?text=${Uri.encodeComponent(message)}');
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    messenger.showSnackBar(const SnackBar(content: Text('Could not open WhatsApp.')));
  }
}
