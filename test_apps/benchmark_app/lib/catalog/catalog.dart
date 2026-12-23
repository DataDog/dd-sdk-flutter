// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/composition_tree/animated_page.dart';
import 'package:benchmark_app/catalog/composition_tree/blur_page.dart';
import 'package:benchmark_app/catalog/composition_tree/clip_page.dart';
import 'package:benchmark_app/catalog/composition_tree/color_matrix_page.dart';
import 'package:benchmark_app/catalog/composition_tree/combined_page.dart';
import 'package:benchmark_app/catalog/composition_tree/composite_page.dart';
import 'package:benchmark_app/catalog/composition_tree/mask_page.dart';
import 'package:benchmark_app/catalog/composition_tree/opacity_page.dart';
import 'package:benchmark_app/catalog/composition_tree/shadow_page.dart';
import 'package:benchmark_app/catalog/controls/buttons_screen.dart';
import 'package:benchmark_app/catalog/controls/inputs_screen.dart';
import 'package:benchmark_app/catalog/views/images_screen.dart';
import 'package:benchmark_app/catalog/views/lists_screen.dart';
import 'package:benchmark_app/catalog/views/navigation_screen.dart';
import 'package:benchmark_app/catalog/views/text_screen.dart';

/// Flutter counterpart of the iOS `CatalogUIKit` outline menu: one simple
/// screen per component, grouped in sections.
class CatalogApp extends StatelessWidget {
  const CatalogApp({
    super.key,
    required this.title,
    this.navigatorObservers = const [],
  });

  final String title;
  final List<NavigatorObserver> navigatorObservers;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: title,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo)),
      navigatorObservers: navigatorObservers,
      home: CatalogMenu(title: title),
    );
  }
}

/// A section of the catalog menu.
enum CatalogSection {
  controls('Controls', Icons.tune),
  views('Views', Icons.view_quilt),
  compositionTree('Composition Tree', Icons.account_tree);

  const CatalogSection(this.title, this.icon);

  final String title;
  final IconData icon;

  List<CatalogPage> get pages => [
    for (final page in CatalogPage.values)
      if (page.section == this) page,
  ];
}

/// A screen of the catalog, in menu order. The enum [name] is the page's stable
/// id: the route name (and RUM view name) and what the tour looks for, so
/// renaming a [title] doesn't break the tour.
enum CatalogPage {
  buttonsChips(CatalogSection.controls, 'Buttons & chips', ButtonsScreen.new),
  inputs(CatalogSection.controls, 'Inputs', InputsScreen.new),
  text(CatalogSection.views, 'Text', TextScreen.new),
  images(CatalogSection.views, 'Images', ImagesScreen.new),
  listsCards(CatalogSection.views, 'Lists & cards', ListsScreen.new),
  navigation(CatalogSection.views, 'Navigation', NavigationScreen.new),
  opacity(CatalogSection.compositionTree, 'Opacity', OpacityPage.new),
  gaussianBlur(CatalogSection.compositionTree, 'Gaussian blur', BlurPage.new),
  colorFilters(CatalogSection.compositionTree, 'Color filters', ColorMatrixPage.new),
  clipping(CatalogSection.compositionTree, 'Clipping', ClipPage.new),
  shadows(CatalogSection.compositionTree, 'Shadows', ShadowPage.new),
  masks(CatalogSection.compositionTree, 'Masks', MaskPage.new),
  compositeOperations(CatalogSection.compositionTree, 'Composite operations', CompositePage.new),
  combinedNested(CatalogSection.compositionTree, 'Combined & nested', CombinedPage.new),
  animated(CatalogSection.compositionTree, 'Animated', AnimatedPage.new);

  const CatalogPage(this.section, this.title, this.builder);

  final CatalogSection section;
  final String title;
  final Widget Function({Key? key}) builder;
}

class CatalogMenu extends StatelessWidget {
  const CatalogMenu({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        children: [
          for (final section in CatalogSection.values)
            ExpansionTile(
              key: PageStorageKey(section.title),
              leading: Icon(section.icon),
              title: Text(section.title),
              initiallyExpanded: true,
              children: [
                for (final page in section.pages)
                  ListTile(
                    key: ValueKey(page),
                    contentPadding: const EdgeInsets.only(left: 56, right: 16),
                    title: Text(page.title),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        settings: RouteSettings(name: page.name),
                        builder: (_) => page.builder(),
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// The layout of every catalog page: an app bar and a padded, scrollable
/// column of [children].
class CatalogScreen extends StatelessWidget {
  const CatalogScreen({super.key, required this.title, required this.children, this.actions});

  final String title;
  final List<Widget> children;

  /// App bar actions.
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: actions),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final c in children) ...[c, const SizedBox(height: 16)],
        ],
      ),
    );
  }
}

/// Small labelled group inside a [CatalogScreen].
class CatalogGroup extends StatelessWidget {
  const CatalogGroup({super.key, required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}
