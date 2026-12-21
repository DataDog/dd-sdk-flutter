// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:benchmark_app/assets.dart';
import 'package:benchmark_app/catalog/catalog.dart';

/// App bars, tab bars and bottom bars shown inline, plus a paged photo view
/// with a page indicator (iOS: toolbars and page control).
class NavigationScreen extends StatefulWidget {
  const NavigationScreen({super.key});

  @override
  State<NavigationScreen> createState() => _NavigationScreenState();
}

class _NavigationScreenState extends State<NavigationScreen> {
  int _navBar = 0;
  int _cupertinoTab = 0;
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    // The bars are shown inline, so drop the bottom inset they would reserve.
    return MediaQuery.removePadding(
      context: context,
      removeBottom: true,
      child: CatalogScreen(
        title: 'Navigation',
        children: [
          AppBar(
            automaticallyImplyLeading: false,
            backgroundColor: Colors.indigo,
            foregroundColor: Colors.white,
            leading: const Icon(Icons.menu),
            title: const Text('App bar'),
            actions: const [Icon(Icons.search), SizedBox(width: 16)],
          ),
          const DefaultTabController(
            length: 3,
            child: TabBar(
              tabs: [
                Tab(icon: Icon(Icons.flight), text: 'Flights'),
                Tab(icon: Icon(Icons.hotel), text: 'Hotels'),
                Tab(icon: Icon(Icons.directions_car), text: 'Cars'),
              ],
            ),
          ),
          NavigationBar(
            selectedIndex: _navBar,
            onDestinationSelected: (i) => setState(() => _navBar = i),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.explore), label: 'Explore'),
              NavigationDestination(
                icon: Badge(label: Text('2'), child: Icon(Icons.bookmark_border)),
                label: 'Saved',
              ),
              NavigationDestination(icon: Icon(Icons.person_outline), label: 'Profile'),
            ],
          ),
          CupertinoTabBar(
            currentIndex: _cupertinoTab,
            onTap: (i) => setState(() => _cupertinoTab = i),
            items: const [
              BottomNavigationBarItem(icon: Icon(CupertinoIcons.house), label: 'Home'),
              BottomNavigationBarItem(icon: Icon(CupertinoIcons.search), label: 'Search'),
              BottomNavigationBarItem(icon: Icon(CupertinoIcons.person), label: 'Me'),
            ],
          ),
          CatalogGroup(
            label: 'Pages',
            child: Column(
              children: [
                SizedBox(
                  height: 160,
                  child: PageView(
                    onPageChanged: (p) => setState(() => _page = p),
                    children: [
                      for (final photo in Photos.all)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(16),
                            child: Image.asset(photo, fit: BoxFit.cover),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < Photos.all.length; i++)
                      Container(
                        width: i == _page ? 18 : 8,
                        height: 8,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: i == _page ? primary : primary.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
