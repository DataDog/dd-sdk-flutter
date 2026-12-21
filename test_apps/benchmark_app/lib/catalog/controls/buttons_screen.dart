// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:benchmark_app/assets.dart';
import 'package:benchmark_app/catalog/catalog.dart';

class ButtonsScreen extends StatefulWidget {
  const ButtonsScreen({super.key});

  @override
  State<ButtonsScreen> createState() => _ButtonsScreenState();
}

class _ButtonsScreenState extends State<ButtonsScreen> {
  final Set<String> _filters = {'Ancient'};
  String _choice = 'Medium';

  @override
  Widget build(BuildContext context) {
    void tap() {}
    return CatalogScreen(
      title: 'Buttons & chips',
      children: [
        CatalogGroup(
          label: 'Material',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton(onPressed: tap, child: const Text('Elevated')),
              FilledButton(onPressed: tap, child: const Text('Filled')),
              OutlinedButton(onPressed: tap, child: const Text('Outlined')),
              TextButton(onPressed: tap, child: const Text('Text')),
              const FilledButton(onPressed: null, child: Text('Disabled')),
            ],
          ),
        ),
        CatalogGroup(
          label: 'Icons',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(onPressed: tap, icon: const Icon(Icons.settings)),
              IconButton.filled(onPressed: tap, icon: const Icon(Icons.share)),
              IconButton.outlined(onPressed: tap, icon: const Icon(Icons.delete)),
              FloatingActionButton.extended(
                heroTag: null,
                onPressed: tap,
                icon: const Icon(Icons.navigation),
                label: const Text('Navigate'),
              ),
            ],
          ),
        ),
        CatalogGroup(
          label: 'Cupertino',
          child: Wrap(
            spacing: 8,
            children: [
              CupertinoButton(onPressed: tap, child: const Text('Plain')),
              CupertinoButton.filled(onPressed: tap, child: const Text('Filled')),
            ],
          ),
        ),
        CatalogGroup(
          label: 'Chips & badges',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final f in ['Ancient', 'Modern'])
                FilterChip(
                  label: Text(f),
                  selected: _filters.contains(f),
                  onSelected: (s) => setState(() => s ? _filters.add(f) : _filters.remove(f)),
                ),
              for (final c in ['Small', 'Medium'])
                ChoiceChip(
                  label: Text(c),
                  selected: _choice == c,
                  onSelected: (_) => setState(() => _choice = c),
                ),
              const Chip(
                avatar: CircleAvatar(backgroundImage: AssetImage(Photos.petra)),
                label: Text('Petra'),
              ),
              const Badge(label: Text('3'), child: Icon(Icons.mail, size: 28)),
            ],
          ),
        ),
      ],
    );
  }
}
