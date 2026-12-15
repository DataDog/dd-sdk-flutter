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

@immutable
final class CatalogItem {
  const CatalogItem(this.title, this.builder);

  final String title;
  final WidgetBuilder builder;

  /// Stable id for keys and RUM view names, e.g. `Gaussian blur` → `gaussian_blur`.
  String get id => title.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '_');
}

@immutable
final class CatalogSection {
  const CatalogSection(this.title, this.icon, this.items);

  final String title;
  final IconData icon;
  final List<CatalogItem> items;
}

final catalogSections = <CatalogSection>[
  CatalogSection('Controls', Icons.tune, [
    CatalogItem('Buttons & chips', (_) => const ButtonsScreen()),
    CatalogItem('Inputs', (_) => const InputsScreen()),
  ]),
  CatalogSection('Views', Icons.view_quilt, [
    CatalogItem('Text', (_) => const TextScreen()),
    CatalogItem('Images', (_) => const ImagesScreen()),
    CatalogItem('Lists & cards', (_) => const ListsScreen()),
    CatalogItem('Navigation', (_) => const NavigationScreen()),
  ]),
  CatalogSection('Composition Tree', Icons.account_tree, [
    CatalogItem('Opacity', (_) => const OpacityPage()),
    CatalogItem('Gaussian blur', (_) => const BlurPage()),
    CatalogItem('Color filters', (_) => const ColorMatrixPage()),
    CatalogItem('Clipping', (_) => const ClipPage()),
    CatalogItem('Shadows', (_) => const ShadowPage()),
    CatalogItem('Masks', (_) => const MaskPage()),
    CatalogItem('Composite operations', (_) => const CompositePage()),
    CatalogItem('Combined & nested', (_) => const CombinedPage()),
    CatalogItem('Animated', (_) => const AnimatedPage()),
  ]),
];

class CatalogMenu extends StatelessWidget {
  const CatalogMenu({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        children: [
          for (final section in catalogSections)
            ExpansionTile(
              key: PageStorageKey(section.title),
              leading: Icon(section.icon),
              title: Text(section.title),
              initiallyExpanded: true,
              children: [
                for (final item in section.items)
                  ListTile(
                    key: ValueKey('catalog_${item.id}'),
                    contentPadding: const EdgeInsets.only(left: 56, right: 16),
                    title: Text(item.title),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        settings: RouteSettings(name: item.id),
                        builder: item.builder,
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

/// Plain screen used by the Controls and Views items.
class CatalogScreen extends StatelessWidget {
  const CatalogScreen({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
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
