import 'package:flutter/material.dart';

/// A high-fidelity reconstruction of the "TheLocads" logo from the reference image.
/// It displays "TheLocads TM" in custom styled colors and font, with the
/// tagline "Window to Local Market" in a light-grey rounded pill container below.
class TheLocadsLogo extends StatelessWidget {
  final double fontSize;

  const TheLocadsLogo({
    super.key,
    this.fontSize = 46.0,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RichText(
              text: TextSpan(
                style: TextStyle(
                  fontFamily: 'Georgia',
                  fontSize: fontSize,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
                children: const [
                  TextSpan(
                    text: 'The',
                    style: TextStyle(color: Color(0xFFD32F2F)), // Red
                  ),
                  TextSpan(
                    text: 'Lo',
                    style: TextStyle(color: Color(0xFFE91E63)), // Pink/Magenta
                  ),
                  TextSpan(
                    text: 'cads',
                    style: TextStyle(color: Color(0xFF1976D2)), // Blue
                  ),
                ],
              ),
            ),
            const SizedBox(width: 2),
            Padding(
              padding: EdgeInsets.only(top: fontSize * 0.1),
              child: Text(
                'TM',
                style: TextStyle(
                  fontFamily: 'Georgia',
                  fontSize: fontSize * 0.35,
                  fontWeight: FontWeight.w500,
                  color: Colors.black87,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFFCCCCCC), // Light grey background
            borderRadius: BorderRadius.circular(30),
          ),
          child: const Text(
            'Window to Local Market',
            style: TextStyle(
              fontFamily: 'Georgia',
              fontSize: 13,
              fontWeight: FontWeight.bold,
              fontStyle: FontStyle.italic,
              color: Colors.black87,
            ),
          ),
        ),
      ],
    );
  }
}
