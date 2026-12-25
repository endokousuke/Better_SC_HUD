import 'package:flutter/material.dart';

const hudCyan = Color(0xFF72E6E0);
const hudMuted = Color(0xFF86A5AD);
const hudRed = Color(0xFFFF646C);
const hudGreen = Color(0xFF65FF80);
const flightOverlayHeading = TextStyle(
  color: hudGreen,
  fontSize: 14.3,
  fontWeight: FontWeight.w500,
  letterSpacing: 1,
);
const flightOverlayLabel = TextStyle(
  color: hudGreen,
  fontSize: 14.3,
  fontWeight: FontWeight.w700,
);
const flightOverlayValue = TextStyle(
  color: hudGreen,
  fontSize: 16.5,
  fontWeight: FontWeight.w700,
  fontFamily: 'monospace',
);
const personalTextScale = 1.1;
const personalOverlayWarningStyle = TextStyle(
  color: hudRed,
  fontSize: 11.5 * personalTextScale * 1.1,
  fontWeight: FontWeight.bold,
);
const hudCardColor = Color(0xFF10232C);
const hudCardBorder = Color(0xFF27535B);
const hudCardRadius = Radius.circular(14);
final hudCardDecoration = BoxDecoration(
  color: hudCardColor,
  borderRadius: const BorderRadius.all(hudCardRadius),
  border: Border.all(color: hudCardBorder),
);
