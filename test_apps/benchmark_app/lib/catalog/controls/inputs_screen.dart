// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/catalog.dart';

/// Every widget with a dedicated Session Replay recorder (checkbox, radio,
/// switch, slider; Material and Cupertino), plus segmented controls and
/// prefilled text fields so input masking is visible without typing.
class InputsScreen extends StatefulWidget {
  const InputsScreen({super.key});

  @override
  State<InputsScreen> createState() => _InputsScreenState();
}

class _InputsScreenState extends State<InputsScreen> {
  bool _switch = true;
  bool _cupertinoSwitch = false;
  bool _checkbox = true;
  bool? _tristate;
  bool _cupertinoCheckbox = true;
  int _radio = 0;
  double _slider = 0.4;
  double _cupertinoSlider = 0.6;
  String _segment = 'Week';
  String _sliding = 'Map';

  final _name = TextEditingController(text: 'Jane Doe');
  final _password = TextEditingController(text: 'hunter2');

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CatalogScreen(
      title: 'Inputs',
      children: [
        CatalogGroup(
          label: 'Switches & checkboxes',
          child: Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Switch(value: _switch, onChanged: (v) => setState(() => _switch = v)),
              CupertinoSwitch(
                value: _cupertinoSwitch,
                onChanged: (v) => setState(() => _cupertinoSwitch = v),
              ),
              Checkbox(value: _checkbox, onChanged: (v) => setState(() => _checkbox = v ?? false)),
              Checkbox(
                tristate: true,
                value: _tristate,
                onChanged: (v) => setState(() => _tristate = v),
              ),
              CupertinoCheckbox(
                value: _cupertinoCheckbox,
                onChanged: (v) => setState(() => _cupertinoCheckbox = v ?? false),
              ),
              const Switch(value: true, onChanged: null),
            ],
          ),
        ),
        CatalogGroup(
          label: 'Radios',
          child: RadioGroup<int>(
            groupValue: _radio,
            onChanged: (v) => setState(() => _radio = v ?? _radio),
            child: const Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Radio(value: 0),
                Text('Standard'),
                Radio(value: 1),
                Text('Express'),
                SizedBox(width: 16),
                CupertinoRadio(value: 2),
                SizedBox(width: 8),
                Text('Cupertino'),
              ],
            ),
          ),
        ),
        CatalogGroup(
          label: 'Sliders',
          child: Column(
            children: [
              Slider(value: _slider, onChanged: (v) => setState(() => _slider = v)),
              CupertinoSlider(
                value: _cupertinoSlider,
                onChanged: (v) => setState(() => _cupertinoSlider = v),
              ),
            ],
          ),
        ),
        CatalogGroup(
          label: 'Segmented',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'Day', label: Text('Day')),
                  ButtonSegment(value: 'Week', label: Text('Week')),
                  ButtonSegment(value: 'Month', label: Text('Month')),
                ],
                selected: {_segment},
                onSelectionChanged: (s) => setState(() => _segment = s.single),
              ),
              const SizedBox(height: 8),
              CupertinoSlidingSegmentedControl<String>(
                groupValue: _sliding,
                children: const {'Map': Text('Map'), 'Transit': Text('Transit'), 'Satellite': Text('Satellite')},
                onValueChanged: (v) => setState(() => _sliding = v ?? _sliding),
              ),
            ],
          ),
        ),
        CatalogGroup(
          label: 'Text fields',
          child: Column(
            children: [
              TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Password (sensitive)'),
              ),
              const SizedBox(height: 12),
              const CupertinoTextField(placeholder: 'Cupertino'),
            ],
          ),
        ),
      ],
    );
  }
}
