import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:techpie/components/components.dart';

class CampusCardPinField extends StatelessWidget {
  const CampusCardPinField({
    super.key,
    required this.controller,
    required this.decoration,
  });

  final TextEditingController controller;
  final InputDecoration decoration;

  @override
  Widget build(BuildContext context) => TpTextField(
        controller: controller,
        label: decoration.labelText,
        hintText: decoration.hintText,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(6),
        ],
        obscureText: true,
        autofillHints: null,
        autocorrect: false,
        enableSuggestions: false,
        showClearButton: false,
      );
}
