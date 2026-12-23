// The remote's connections, set by hand (23 Dec 2026). The user: "I also would like to change how
// navigation works with buttons from the TV, but this should be done in a more manual method". The
// connections are drawn in the TV Navigation Designer (its own tool, the tv-nav-designer folder
// beside this one) on pictures of these pages, and saved to assets/tv_navigation.json, read here.
//
// A page is a [TvNavPage]; its parts are [TvNavZone]s (the tabs, the grid, the buttons), and a
// button can be a [TvNavItem]. A connection says: from this zone (or button), this arrow (or Back)
// goes to that zone. Inside a zone the arrows still move from item to item; its connection is used
// at the zone's edge. A button's own connection is used straight away. Anything with no connection
// works as it always did (tv_focus.dart), as does one whose zone isn't on the page at the moment.
//
// A page can show one of several others inside it (Settings: Appearance, Playback…). Each is a page
// of its own to the designer, "settings-appearance", and what's connected on "settings" goes for all
// of them ([TvNavPage.part]). There, a zone's headings make parts of it ([TvNavZone.headings]): each
// heading and what's under it is a zone too, with its switches, choices and buttons as its items.
//
// tool/tv_nav_export_test.dart makes the designer's pictures and list of zones from the real pages.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tv_focus.dart';
import 'tv_widgets.dart' show TvPressable;

/// Where a press goes: a zone, "zone/item", [stay] (nowhere) or [leave] (what Back does from the
/// top of a page).
class TvNavLink {
  const TvNavLink(this.to, {this.land = 'nearest', this.fromItem = false});
  final String to;

  /// Which item of the zone gets focus: "nearest", "first" or "last" (the last one used).
  final String land;

  /// The connection belongs to the button itself, not its zone.
  final bool fromItem;

  static const stay = '@stay', leave = '@back';
}

/// Every connection: page, then zone or zone/item, then "up", "down", "left", "right" or "back".
class TvNavMap {
  const TvNavMap(this.pages);
  final Map<String, Map<String, Map<String, TvNavLink>>> pages;

  /// The connections in use (none until [load]).
  static TvNavMap current = const TvNavMap({});

  static const asset = 'assets/tv_navigation.json';
  static const keys = {'up', 'down', 'left', 'right', 'back'};

  /// Reads the app's own copy. A missing or damaged one leaves the remote as it always was.
  static Future<void> load() async {
    try {
      current = TvNavMap.fromJson(jsonDecode(await rootBundle.loadString(asset)));
    } catch (e) {
      debugPrint('HomeTunes: no TV connections ($e)');
    }
  }

  /// Anything that isn't a connection is skipped, so one bad line can't lose the rest.
  factory TvNavMap.fromJson(Object? json) {
    final out = <String, Map<String, Map<String, TvNavLink>>>{};
    final pages = json is Map ? json['pages'] : null;
    if (pages is Map) {
      for (final MapEntry(key: page, value: body) in pages.entries) {
        final links = body is Map ? body['links'] : null;
        if (links is! Map) continue;
        for (final MapEntry(key: from, value: byKey) in links.entries) {
          if (byKey is! Map) continue;
          for (final MapEntry(:key, :value) in byKey.entries) {
            final to = value is Map ? value['to'] : null;
            if (!keys.contains(key) || to is! String || to.isEmpty) continue;
            final land = (value as Map)['land'];
            ((out['$page'] ??= {})['$from'] ??= {})['$key'] =
                TvNavLink(to, land: land is String ? land : 'nearest', fromItem: '$from'.contains('/'));
          }
        }
      }
    }
    return TvNavMap(out);
  }

  /// [pageIds]: the page and the ones its connections come from after its own ([TvNavPageState.ids]).
  TvNavLink? link(List<String> pageIds, String zone, String? item, String key) {
    TvNavLink? find(String from) {
      for (final p in pageIds) {
        if (pages[p]?[from]?[key] case final link?) return link;
      }
      return null;
    }

    return (item == null ? null : find('$zone/$item')) ?? find(zone);
  }
}

/// A page the designer knows, by [id] ("videos", "album"). Its zones find each other through it.
class TvNavPage extends StatefulWidget {
  const TvNavPage({super.key, required this.id, this.part, required this.child});
  final String id;

  /// Which of the pages inside it is showing ("appearance" in Settings).
  final String? part;
  final Widget child;

  @override
  State<TvNavPage> createState() => TvNavPageState();
}

class TvNavPageState extends State<TvNavPage> {
  static final _all = <TvNavPageState>{};

  final zones = <String, TvNavZoneState>{};

  /// Scrolls the page back up, for a zone at its top that has scrolled away. Returns false when
  /// it's at the top already. Set by the page's grid.
  bool Function()? toTop;

  String get id => widget.id;

  /// Whose connections it uses, first the page showing inside it.
  List<String> get ids => [if (widget.part != null) '${widget.id}-${widget.part}', widget.id];

  /// Whether the page showing inside it has connections of its own.
  bool get hasOwnPart => widget.part != null && TvNavMap.current.pages.containsKey(ids.first);

  /// The page on screen: in the tab showing, with nothing over it.
  static TvNavPageState? get showing {
    for (final p in _all.toList().reversed) {
      if (!p.mounted) continue;
      final route = ModalRoute.of(p.context);
      if ((route == null || route.isCurrent) && Visibility.of(p.context)) return p;
    }
    return null;
  }

  static TvNavPageState? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PageScope>()?.page;

  @override
  void initState() {
    super.initState();
    _all.add(this);
  }

  @override
  void dispose() {
    _all.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _PageScope(page: this, child: widget.child);
}

class _PageScope extends InheritedWidget {
  const _PageScope({required this.page, required super.child});
  final TvNavPageState page;

  @override
  bool updateShouldNotify(_PageScope old) => old.page != page;
}

/// A button in a zone the designer can connect on its own.
class TvNavItem extends StatelessWidget {
  const TvNavItem({super.key, required this.id, this.several = false, required this.child});
  final String id;

  /// It can hold more than one thing the remote goes to (a setting with a row of buttons): each is
  /// then "id.label". On its own it's just the id, whatever its label.
  final bool several;
  final Widget child;

  /// The id of the thing with focus node [n]: its own, or from its label where the zone says so
  /// ([TvNavZone.labels]). Null: it goes with its zone.
  static String? of(FocusNode n) {
    final context = n.context;
    if (context == null || !context.mounted) return null;
    TvNavItem? item;
    Element? at;
    TvNavZone? zone;
    context.visitAncestorElements((e) {
      if (e.widget case final TvNavItem i when item == null) {
        item = i;
        at = e;
      }
      if (e.widget case final TvNavZone z) {
        zone = z;
        return false;
      }
      return true;
    });
    if (item case final i? when !i.several) return i.id;
    if (item == null) return zone?.labels ?? false ? slug(labelOf(n)) : null;
    final others = [for (final o in n.enclosingScope?.traversalDescendants ?? const <FocusNode>[]) if (o != n && tvCanGo(o) && _inside(o, at!)) o];
    if (others.isEmpty) return item!.id;
    // Several with the same label (Sound for TV, for anime, for films): numbered, in the order they're seen.
    final name = slug(labelOf(n)) ?? 'item';
    bool before(Rect a, Rect b) => (a.top - b.top).abs() > 6 ? a.top < b.top : a.left < b.left;
    final same = others.where((o) => before(o.rect, n.rect) && (slug(labelOf(o)) ?? 'item') == name).length;
    return '${item!.id}.$name${same == 0 ? '' : '-${same + 1}'}';
  }

  static bool _inside(FocusNode n, Element e) {
    var found = false;
    n.context?.visitAncestorElements((a) {
      found = a == e;
      return !found && a.widget is! TvNavZone;
    });
    return found;
  }

  /// What a thing is called: what it says it is, its first words, or its tooltip.
  static String labelOf(FocusNode n) {
    final c = n.context;
    if (c == null) return '';
    if (c.findAncestorWidgetOfExactType<TvPressable>()?.semanticLabel case final label?) return label;
    String? text, tip;
    void visit(Element e) {
      if (text != null) return;
      switch (e.widget) {
        case Text(:final data?):
          text = data;
        case Tooltip(:final message?):
          tip ??= message;
          e.visitChildren(visit);
        default:
          e.visitChildren(visit);
      }
    }

    (c as Element).visitChildren(visit);
    if (text == null && tip == null) {
      // An icon button's tooltip, or a slider's row.
      c.visitAncestorElements((e) {
        if (e.widget case Tooltip(:final message?)) tip = message;
        return tip == null && e.widget is! TvNavItem && e.widget is! TvNavZone;
      });
    }
    return text ?? tip ?? '';
  }

  /// "Music folders" as "music-folders"; null if there's nothing left of it.
  static String? slug(String label) {
    final s = label.toLowerCase().replaceAll(RegExp(r"['’]"), '').replaceAll(RegExp('[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
    return s.isEmpty ? null : (s.length > 60 ? s.substring(0, 60) : s);
  }

  /// A button's id from its key ("tv-film-start-over": "start-over"), else from its icon. Null:
  /// it goes with its zone.
  static String? idFor(Key? key, IconData? icon) {
    if (key is ValueKey<String> && key.value.startsWith('tv-')) {
      return key.value.replaceFirst(RegExp(r'^tv-(page-|film-|group-|video-|np-|show-|downloads-)?'), '');
    }
    if (icon == Icons.play_arrow || icon == Icons.pause) return 'play';
    if (icon == Icons.shuffle) return 'shuffle';
    if (icon == Icons.replay) return 'start-over';
    if (icon == Icons.favorite || icon == Icons.favorite_border) return 'favourite';
    if (icon == Icons.more_horiz) return 'more';
    return null;
  }

  static Widget wrap(String? id, Widget child) => id == null ? child : TvNavItem(id: id, child: child);

  @override
  Widget build(BuildContext context) => child;
}

/// A heading in a zone with [TvNavZone.headings]: it and what's below it, up to the next one.
class TvNavHeading extends StatelessWidget {
  const TvNavHeading(this.title, {super.key, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// One part of a page. It draws nothing of its own (so it can go round a sliver too).
class TvNavZone extends StatefulWidget {
  const TvNavZone({super.key, required this.id, required this.child, this.shared = false, this.labels = false, this.headings = false, this.showing, this.toStart, this.toLast});
  final String id;
  final Widget child;

  /// On screen beside every page (the menu): its connections are those of the page showing.
  final bool shared;

  /// Its things are always the same ones (tabs, keys, options), so each can be connected by its label.
  final bool labels;

  /// Its [TvNavHeading]s divide it into parts, each a zone of its own.
  final bool headings;

  /// The one coming in always lands on, unless the connection names another (the list of pages in
  /// Settings: the page showing).
  final FocusNode? Function()? showing;

  /// A long list: go to its very first item, or the last one used, wherever it's scrolled to.
  final VoidCallback? toStart, toLast;

  @override
  State<TvNavZone> createState() => TvNavZoneState();
}

class TvNavZoneState extends State<TvNavZone> {
  static final shared = <String, TvNavZoneState>{};

  /// Back was used here: its letting go is taken too, wherever focus is by then (Android goes
  /// back when Back is let go).
  static bool _backTaken = false;

  final _node = FocusNode(debugLabel: 'tv nav zone', skipTraversal: true, canRequestFocus: false);
  TvNavPageState? _page;
  FocusNode? _last;
  bool _tv = false;

  /// The things in it the remote can go to now.
  List<FocusNode> get nodes => [for (final n in _node.traversalDescendants) if (n is! FocusScopeNode && tvCanGo(n)) n];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tv = tvModeOf(context);
    if (widget.shared) {
      shared[widget.id] = this;
      return;
    }
    final page = TvNavPageState.of(context);
    if (page != _page) _leavePage();
    _page = page;
    page?.zones[widget.id] = this;
  }

  void _leavePage() {
    if (identical(_page?.zones[widget.id], this)) _page!.zones.remove(widget.id);
  }

  @override
  void dispose() {
    _leavePage();
    if (identical(shared[widget.id], this)) shared.remove(widget.id);
    _node.dispose();
    super.dispose();
  }

  static final _arrows = {
    LogicalKeyboardKey.arrowUp: ('up', TraversalDirection.up),
    LogicalKeyboardKey.arrowDown: ('down', TraversalDirection.down),
    LogicalKeyboardKey.arrowLeft: ('left', TraversalDirection.left),
    LogicalKeyboardKey.arrowRight: ('right', TraversalDirection.right),
  };

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    final k = e.logicalKey;
    final back = k == LogicalKeyboardKey.goBack || k == LogicalKeyboardKey.escape;
    if (back && e is! KeyDownEvent) {
      if (!_backTaken) return KeyEventResult.ignored;
      if (e is KeyUpEvent) _backTaken = false;
      return KeyEventResult.handled;
    }
    final arrow = _arrows[k];
    if (!_tv || e is KeyUpEvent || (arrow == null && !back)) return KeyEventResult.ignored;
    if (back) _backTaken = false;
    final from = FocusManager.instance.primaryFocus;
    final page = widget.shared ? TvNavPageState.showing : _page;
    if (from == null || from.context == null || page == null) return KeyEventResult.ignored;
    _last = from;
    final used = _use(page, from, arrow?.$1 ?? 'back', arrow?.$2);
    if (used == null) {
      // Nothing is left of the menu, but Flutter would find a page covered by this one, slid
      // that way, and the focus was lost from sight (23 Dec 2026).
      return widget.shared && k == LogicalKeyboardKey.arrowLeft ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (used && back) _backTaken = k == LogicalKeyboardKey.goBack;
    return used ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  /// Uses the connection for [key] from what has focus, if there's one. For a page that has to do
  /// something of its own first (Settings shows the page its list is on).
  bool press(String key) {
    final from = FocusManager.instance.primaryFocus, page = _page;
    if (from == null || page == null || !nodes.contains(from)) return false;
    return _use(page, from, key, _arrows.values.where((a) => a.$1 == key).firstOrNull?.$2) ?? false;
  }

  /// Null: no connection. False: left to the usual way (one that isn't on the page, or a plain Back).
  bool? _use(TvNavPageState page, FocusNode from, String key, TraversalDirection? direction) {
    final item = TvNavItem.of(from);
    // The part of the zone it's in first, then the whole zone.
    if (widget.headings && page.hasOwnPart) {
      final part = parts.where((p) => p.nodes.contains(from)).firstOrNull;
      if (part != null) {
        final link = TvNavMap.current.link(page.ids, part.id, item, key);
        if (link != null) return _follow(page, link, from, part.nodes, direction);
      }
    }
    final link = TvNavMap.current.link(page.ids, widget.id, item, key);
    return link == null ? null : _follow(page, link, from, nodes, direction);
  }

  bool _follow(TvNavPageState page, TvNavLink link, FocusNode from, List<FocusNode> among, TraversalDirection? direction) {
    if (direction != null && !link.fromItem) {
      // Not at the zone's edge yet: along to the next item.
      final next = nearestInDirection(from.rect, direction, [for (final n in among) if (n != from) n]);
      if (next != null) {
        tvFocusOn(next, direction);
        return true;
      }
    }
    if (link.to == TvNavLink.leave) {
      if (direction == null) {
        // The usual Back, past the page's own steps up its rows (TvBackSteps).
        tvLeavingPage = true;
        scheduleMicrotask(() => tvLeavingPage = false);
        return false;
      }
      Navigator.of(context, rootNavigator: true).maybePop();
      return true;
    }
    return link.to == TvNavLink.stay || _go(page, link, from.rect, direction);
  }

  /// The parts its headings make, top first, with what's in each. What's above the first heading
  /// is "top".
  List<({String id, String title, List<FocusNode> nodes})> get parts {
    final headings = <(double, String)>[];
    void visit(Element e) {
      if (e.widget case final TvNavHeading h) {
        final box = e.findRenderObject();
        if (box is RenderBox && box.attached && box.hasSize) headings.add((box.localToGlobal(Offset.zero).dy, h.title));
        return;
      }
      e.visitChildren(visit);
    }

    context.visitChildElements(visit);
    headings.sort((a, b) => a.$1.compareTo(b.$1));
    final out = [(id: 'top', title: 'Top', nodes: <FocusNode>[]), for (final h in headings) (id: TvNavItem.slug(h.$2) ?? 'part', title: h.$2, nodes: <FocusNode>[])];
    for (final n in nodes) {
      out[headings.where((h) => h.$1 <= n.rect.center.dy).length].nodes.add(n);
    }
    return [for (final p in out) if (p.nodes.isNotEmpty) p];
  }

  static bool _go(TvNavPageState page, TvNavLink link, Rect from, TraversalDirection? direction) {
    final parts = link.to.split('/');
    final item = parts.length > 1 ? parts[1] : null;
    bool enter() {
      final zone = page.zones[parts.first] ?? shared[parts.first];
      if (zone != null && zone.mounted) return zone._enter(zone.nodes, item, link.land, from, direction);
      for (final z in page.zones.values) {
        if (!z.widget.headings || !z.mounted) continue;
        for (final p in z.parts) {
          if (p.id == parts.first) return z._enter(p.nodes, item, link.land, from, direction, whole: false);
        }
      }
      return false;
    }

    if (enter()) return true;
    // Perhaps scrolled off the top (a long list under a page's buttons): back up, then look again.
    if (page.toTop?.call() != true) return false;
    WidgetsBinding.instance.addPostFrameCallback((_) => enter());
    WidgetsBinding.instance.scheduleFrame();
    return true;
  }

  /// Goes to one of [all]: the [whole] zone's things, or those of one of its parts.
  bool _enter(List<FocusNode> all, String? item, String land, Rect from, TraversalDirection? direction, {bool whole = true}) {
    if (all.isEmpty) return false;
    final d = direction ?? TraversalDirection.up;
    if (item != null) {
      final wanted = all.where((n) => TvNavItem.of(n) == item).firstOrNull;
      if (wanted != null) {
        tvGoingToOne = true;
        tvFocusOn(wanted, d);
        WidgetsBinding.instance.addPostFrameCallback((_) => tvGoingToOne = false);
        WidgetsBinding.instance.scheduleFrame();
        return true;
      }
    }
    if (widget.showing?.call() case final here? when all.contains(here)) {
      tvFocusOn(here, d);
      return true;
    }
    if (land == 'last') {
      if (whole && widget.toLast != null) {
        widget.toLast!();
        return true;
      }
      if (all.contains(_last)) {
        tvFocusOn(_last!, d);
        return true;
      }
    }
    if (land == 'nearest' && direction != null) {
      final near = nearestInDirection(from, direction, all, levelOnly: false);
      if (near != null) {
        tvFocusOn(near, d);
        return true;
      }
    }
    if (!whole) {
      tvFocusOn(all.reduce((a, b) => b.rect.top < a.rect.top - 6 || (b.rect.top - a.rect.top).abs() <= 6 && b.rect.left < a.rect.left ? b : a), d);
      return true;
    }
    if (widget.toStart != null) {
      widget.toStart!();
      return true;
    }
    return tvFocusFirstIn(_node);
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _node,
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: _key,
        child: widget.child,
      );
}
