// NetFusion Remote: linke Spalte der Startseite mit dem Hinweis zum Zugang.
import 'package:flutter/material.dart';

const nfSpaltenBreite = 200.0;
const nfHinweisRand = EdgeInsets.only(left: 20, right: 16, top: 16, bottom: 5);

/// Ist das Fenster zu niedrig, lässt sich die Spalte scrollen, statt unten abgeschnitten zu werden.
class NfStartspalte extends StatelessWidget {
  const NfStartspalte(
      {Key? key, this.controller, this.inhaltKey, required this.children})
      : super(key: key);

  final ScrollController? controller;
  final Key? inhaltKey;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(children: [
        Expanded(
          child: SingleChildScrollView(
            controller: controller,
            child: Column(key: inhaltKey, children: children),
          ),
        ),
      ]);
}

class NfHinweistext extends StatelessWidget {
  const NfHinweistext(this.text, {Key? key}) : super(key: key);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        overflow: TextOverflow.clip,
        style: Theme.of(context).textTheme.bodySmall,
      );
}
