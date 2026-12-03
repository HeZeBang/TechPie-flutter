import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class CampusCardPinField extends StatelessWidget {
  const CampusCardPinField({super.key, required this.controller, required this.decoration});

  final TextEditingController controller;
  final InputDecoration decoration;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        decoration: decoration,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        maxLength: 6,
        obscureText: true,
        autofillHints: null,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
      );
}
