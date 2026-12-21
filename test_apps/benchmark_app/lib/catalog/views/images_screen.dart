// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:benchmark_app/assets.dart';
import 'package:benchmark_app/catalog/catalog.dart';

class ImagesScreen extends StatelessWidget {
  const ImagesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CatalogScreen(
      title: 'Images',
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.asset(Photos.petra, height: 180, width: double.infinity, fit: BoxFit.cover),
        ),
        CatalogGroup(
          label: 'Fits & shapes',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final fit in [BoxFit.cover, BoxFit.contain, BoxFit.fill])
                Container(
                  width: 80,
                  height: 56,
                  color: Colors.black12,
                  child: Image.asset(Photos.tajMahal, fit: fit),
                ),
              const CircleAvatar(radius: 28, backgroundImage: AssetImage(Photos.machuPicchu)),
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.indigo, width: 3),
                  borderRadius: BorderRadius.circular(8),
                  image: const DecorationImage(image: AssetImage(Photos.pyramids), fit: BoxFit.cover),
                ),
              ),
            ],
          ),
        ),
        const CatalogGroup(
          label: 'Transparent PNG, tinted',
          child: Wrap(
            spacing: 12,
            children: [
              Image(image: AssetImage(Cutouts.colosseum), height: 80),
              Image(
                image: AssetImage(Cutouts.colosseum),
                height: 80,
                color: Colors.indigo,
                colorBlendMode: BlendMode.srcIn,
              ),
            ],
          ),
        ),
        CatalogGroup(
          label: 'Network (needs connectivity)',
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.network(
              'https://picsum.photos/id/1015/600/240',
              height: 120,
              width: double.infinity,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                height: 120,
                color: Colors.black12,
                alignment: Alignment.center,
                child: const Text('Offline'),
              ),
            ),
          ),
        ),
        const CatalogGroup(
          label: 'Icons',
          child: Wrap(
            spacing: 12,
            children: [
              Icon(Icons.favorite, color: Colors.red, size: 32),
              Icon(Icons.star, color: Colors.amber, size: 32),
              Icon(Icons.photo_camera_outlined, size: 32),
              Icon(CupertinoIcons.heart_fill, color: CupertinoColors.systemPink, size: 32),
              Icon(CupertinoIcons.location_solid, size: 32),
            ],
          ),
        ),
      ],
    );
  }
}
