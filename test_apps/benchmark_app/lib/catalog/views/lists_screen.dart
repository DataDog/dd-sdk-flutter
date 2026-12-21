// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:benchmark_app/assets.dart';
import 'package:benchmark_app/catalog/catalog.dart';

const _wonders = [
  ('Petra', 'Jordan', Photos.petra),
  ('Machu Picchu', 'Peru', Photos.machuPicchu),
  ('Colosseum', 'Italy', Photos.colosseum),
  ('Taj Mahal', 'India', Photos.tajMahal),
  ('Great Wall', 'China', Photos.greatWall),
  ('Pyramids', 'Egypt', Photos.pyramids),
];

class ListsScreen extends StatefulWidget {
  const ListsScreen({super.key});

  @override
  State<ListsScreen> createState() => _ListsScreenState();
}

class _ListsScreenState extends State<ListsScreen> {
  bool _notifications = true;

  @override
  Widget build(BuildContext context) {
    return CatalogScreen(
      title: 'Lists & cards',
      children: [
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Image.asset(Photos.colosseum, height: 140, width: double.infinity, fit: BoxFit.cover),
              const ListTile(
                title: Text('Colosseum'),
                subtitle: Text('Rome, Italy · built 70–80 AD'),
                trailing: Icon(Icons.bookmark_border),
              ),
            ],
          ),
        ),
        CatalogGroup(
          label: 'Horizontal',
          child: SizedBox(
            height: 110,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final (name, _, photo) in _wonders)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Stack(
                        children: [
                          Image.asset(photo, width: 100, height: 110, fit: BoxFit.cover),
                          Positioned(
                            left: 6,
                            bottom: 6,
                            child: Text(name, style: const TextStyle(color: Colors.white, fontSize: 12)),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        CatalogGroup(
          label: 'Material tiles',
          child: Card.outlined(
            child: Column(
              children: [
                for (final (name, country, photo) in _wonders.take(3))
                  ListTile(
                    leading: CircleAvatar(backgroundImage: AssetImage(photo)),
                    title: Text(name),
                    subtitle: Text(country),
                    trailing: const Icon(Icons.chevron_right),
                  ),
                SwitchListTile(
                  secondary: const Icon(Icons.notifications),
                  title: const Text('Notifications'),
                  value: _notifications,
                  onChanged: (v) => setState(() => _notifications = v),
                ),
              ],
            ),
          ),
        ),
        CupertinoListSection.insetGrouped(
          margin: EdgeInsets.zero,
          header: const Text('Cupertino grouped'),
          children: [
            for (final (name, country, _) in _wonders.skip(3))
              CupertinoListTile(
                title: Text(name),
                additionalInfo: Text(country),
                trailing: const CupertinoListTileChevron(),
              ),
          ],
        ),
      ],
    );
  }
}
