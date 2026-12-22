import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
    DeviceOrientation.portraitUp,
  ]);
  runApp(const NusaStreamApp());
}

class NusaStreamApp extends StatelessWidget {
  const NusaStreamApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NusaStream TV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF09090B),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF06B6D4),
          secondary: Color(0xFF10B981),
          surface: Color(0xFF18181B),
        ),
      ),
      home: const HomePage(),
    );
  }
}

class StreamSource {
  final String url;
  final String referer;
  final String origin;
  final String ua;

  StreamSource({
    required this.url,
    required this.referer,
    required this.origin,
    required this.ua,
  });
}

class Channel {
  final String name;
  final String logo;
  final String group;
  final List<StreamSource> sources;

  Channel({
    required this.name,
    required this.logo,
    required this.group,
    required this.sources,
  });

  String get primaryKey => name.trim().toLowerCase();
}

class SportEvent {
  final String time;
  final String sport;
  final String league;
  final String title;
  final String status;
  final String channelKeyword;

  SportEvent({
    required this.time,
    required this.sport,
    required this.league,
    required this.title,
    required this.status,
    required this.channelKeyword,
  });

  factory SportEvent.fromJson(Map<String, dynamic> j) => SportEvent(
        time: (j['time'] ?? '').toString(),
        sport: (j['sport'] ?? 'Olahraga').toString(),
        league: (j['league'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        status: (j['status'] ?? 'SEGERA').toString(),
        channelKeyword: (j['channel_keyword'] ?? '').toString(),
      );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const String defaultPlaylistUrl =
      'https://nusastream-proxy.endarko.workers.dev/playlist';
  static const String eventsUrl =
      'https://nusastream-proxy.endarko.workers.dev/events';

  List<String> extraPlaylists = [];
  List<Channel> allChannels = [];
  List<Channel> filteredChannels = [];
  List<SportEvent> sportEvents = [];
  List<String> categories = ['Semua', 'Favorit'];
  Set<String> favorites = {};
  String activeCategory = 'Semua';
  String searchQuery = '';

  Channel? activeChannel;
  int activeSourceIndex = 0;

  bool isLoadingList = true;
  String? listError;

  VideoPlayerController? _controller;
  bool isBufferingVideo = false;
  String? videoError;

  @override
  void initState() {
    super.initState();
    _loadPrefsAndData();
  }

  Future<void> _loadPrefsAndData() async {
    final prefs = await SharedPreferences.getInstance();
    favorites = (prefs.getStringList('ns_favs') ?? []).toSet();
    extraPlaylists = prefs.getStringList('ns_extra_playlists') ?? [];
    await Future.wait([_fetchAllPlaylists(), _fetchEvents()]);
  }

  Future<void> _fetchAllPlaylists() async {
    setState(() {
      isLoadingList = true;
      listError = null;
    });

    final urls = [defaultPlaylistUrl, ...extraPlaylists];
    final Map<String, Channel> merged = {};

    try {
      for (final url in urls) {
        try {
          final res = await http
              .get(Uri.parse(url))
              .timeout(const Duration(seconds: 20));
          if (res.statusCode != 200) continue;

          final data = jsonDecode(utf8.decode(res.bodyBytes));
          final list = (data['channels'] as List?) ?? [];

          for (final item in list) {
            final j = item as Map<String, dynamic>;
            final streamUrl = (j['url'] ?? '').toString().trim();
            if (streamUrl.isEmpty) continue;

            final name = (j['name'] ?? 'Channel').toString().trim();
            final key = name.toLowerCase();
            final source = StreamSource(
              url: streamUrl,
              referer: (j['referer'] ?? '').toString(),
              origin: (j['origin'] ?? '').toString(),
              ua: (j['ua'] ?? '').toString(),
            );

            if (merged.containsKey(key)) {
              final existing = merged[key]!;
              if (!existing.sources.any((s) => s.url == streamUrl)) {
                existing.sources.add(source);
              }
            } else {
              merged[key] = Channel(
                name: name,
                logo: (j['logo'] ?? '').toString(),
                group: (j['group'] ?? 'Lainnya').toString(),
                sources: [source],
              );
            }
          }
        } catch (_) {
          // Otomatis lanjut ke URL playlist berikutnya jika yang ini gagal
        }
      }

      if (merged.isEmpty) {
        throw Exception('Semua playlist gagal dimuat');
      }

      final result = merged.values.toList();
      final groupCount = <String, int>{};
      for (final c in result) {
        groupCount[c.group] = (groupCount[c.group] ?? 0) + 1;
      }
      final sortedGroups = groupCount.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));

      setState(() {
        allChannels = result;
        categories = [
          'Semua',
          'Favorit',
          ...sortedGroups.take(20).map((e) => e.key),
        ];
        isLoadingList = false;
      });
      _applyFilter();

      if (activeChannel == null && allChannels.isNotEmpty) {
        _playChannel(allChannels.first, sourceIndex: 0);
      }
    } catch (e) {
      setState(() {
        isLoadingList = false;
        listError = e.toString();
      });
    }
  }

  Future<void> _fetchEvents() async {
    try {
      final res = await http
          .get(Uri.parse(eventsUrl))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = jsonDecode(utf8.decode(res.bodyBytes));
        final list = (data['events'] as List?) ?? [];
        setState(() {
          sportEvents = list
              .map((e) => SportEvent.fromJson(e as Map<String, dynamic>))
              .toList();
        });
      }
    } catch (_) {}
  }

  void _applyFilter() {
    final q = searchQuery.trim().toLowerCase();
    setState(() {
      filteredChannels = allChannels.where((ch) {
        if (activeCategory == 'Favorit' && !favorites.contains(ch.primaryKey)) {
          return false;
        }
        if (activeCategory != 'Semua' &&
            activeCategory != 'Favorit' &&
            ch.group != activeCategory) {
          return false;
        }
        if (q.isNotEmpty &&
            !ch.name.toLowerCase().contains(q) &&
            !ch.group.toLowerCase().contains(q)) {
          return false;
        }
        return true;
      }).toList();
    });
  }

  Future<void> _toggleFav(Channel ch) async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      if (favorites.contains(ch.primaryKey)) {
        favorites.remove(ch.primaryKey);
      } else {
        favorites.add(ch.primaryKey);
      }
    });
    await prefs.setStringList('ns_favs', favorites.toList());
    _applyFilter();
  }

  Future<void> _playChannel(Channel ch, {int sourceIndex = 0}) async {
    setState(() {
      activeChannel = ch;
      activeSourceIndex = sourceIndex;
      isBufferingVideo = true;
      videoError = null;
    });

    final old = _controller;
    _controller = null;
    await old?.dispose();

    final src = ch.sources[sourceIndex];
    final headers = <String, String>{};
    if (src.ua.isNotEmpty) headers['User-Agent'] = src.ua;
    if (src.referer.isNotEmpty) headers['Referer'] = src.referer;
    if (src.origin.isNotEmpty) headers['Origin'] = src.origin;

    try {
      final ctrl = VideoPlayerController.networkUrl(
        Uri.parse(src.url),
        httpHeaders: headers,
      );
      _controller = ctrl;
      await ctrl.initialize().timeout(const Duration(seconds: 12));
      await ctrl.play();
      if (mounted) {
        setState(() {
          isBufferingVideo = false;
        });
      }
    } catch (e) {
      // Auto-Fallback: langsung pindah ke Server 2, 3, dst. jika Server 1 gagal
      if (sourceIndex + 1 < ch.sources.length) {
        if (mounted) {
          _playChannel(ch, sourceIndex: sourceIndex + 1);
        }
        return;
      }

      if (mounted) {
        setState(() {
          isBufferingVideo = false;
          videoError =
              'Semua server (${ch.sources.length}) untuk ${ch.name} sedang offline.';
        });
      }
    }
  }

  void _openEventsSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF18181B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          maxChildSize: 0.9,
          builder: (_, scrollCtrl) {
            return Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    children: [
                      const Icon(Icons.sports_soccer,
                          color: Color(0xFF22D3EE)),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Jadwal Event Olahraga',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.refresh, size: 20),
                        onPressed: () async {
                          await _fetchEvents();
                          if (ctx.mounted) Navigator.pop(ctx);
                          _openEventsSheet();
                        },
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Color(0xFF27272A)),
                Expanded(
                  child: sportEvents.isEmpty
                      ? const Center(
                          child: Text(
                            'Belum ada jadwal pertandingan hari ini.',
                            style: TextStyle(color: Colors.white54),
                          ),
                        )
                      : ListView.separated(
                          controller: scrollCtrl,
                          padding: const EdgeInsets.all(12),
                          itemCount: sportEvents.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final ev = sportEvents[i];
                            final isLive = ev.status.toUpperCase() == 'LIVE';
                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFF09090B),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isLive
                                      ? Colors.redAccent.withOpacity(0.6)
                                      : const Color(0xFF27272A),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                color: isLive
                                                    ? Colors.red
                                                    : const Color(0xFF27272A),
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                              ),
                                              child: Text(
                                                ev.status,
                                                style: const TextStyle(
                                                    fontSize: 9,
                                                    fontWeight:
                                                        FontWeight.bold),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              '${ev.time} • ${ev.league}',
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.white60),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          ev.title,
                                          style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.bold),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${ev.sport} • Channel: ${ev.channelKeyword}',
                                          style: const TextStyle(
                                              fontSize: 11,
                                              color: Color(0xFF22D3EE)),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF06B6D4),
                                      foregroundColor: Colors.black,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 8),
                                    ),
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      if (allChannels.isEmpty) return;
                                      final kw =
                                          ev.channelKeyword.toLowerCase();
                                      final match = allChannels.firstWhere(
                                        (c) =>
                                            c.name.toLowerCase().contains(kw),
                                        orElse: () => allChannels.first,
                                      );
                                      _playChannel(match, sourceIndex: 0);
                                    },
                                    child: const Text(
                                      'Tonton',
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _openManagePlaylistsDialog() {
    final textCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF18181B),
          title: const Text('Kelola URL Playlist',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: textCtrl,
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    hintText: 'Tempel URL playlist JSON tambahan...',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                ...extraPlaylists.map(
                  (u) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(u,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11)),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete,
                          size: 18, color: Colors.redAccent),
                      onPressed: () async {
                        extraPlaylists.remove(u);
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setStringList(
                            'ns_extra_playlists', extraPlaylists);
                        setDialogState(() {});
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Tutup'),
            ),
            ElevatedButton(
              onPressed: () async {
                final val = textCtrl.text.trim();
                if (val.isNotEmpty && !extraPlaylists.contains(val)) {
                  extraPlaylists.add(val);
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setStringList(
                      'ns_extra_playlists', extraPlaylists);
                  textCtrl.clear();
                  setDialogState(() {});
                }
                if (ctx.mounted) Navigator.pop(ctx);
                _fetchAllPlaylists();
              },
              child: const Text('Simpan & Muat'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlayer() {
    return Container(
      color: Colors.black,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (_controller != null && _controller!.value.isInitialized)
            Center(
              child: AspectRatio(
                aspectRatio: _controller!.value.aspectRatio,
                child: VideoPlayer(_controller!),
              ),
            ),
          if (isBufferingVideo)
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(color: Color(0xFF06B6D4)),
                const SizedBox(height: 10),
                Text(
                  'Memuat ${activeChannel?.name ?? ''} (Server ${activeSourceIndex + 1})...',
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          if (videoError != null && !isBufferingVideo)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline,
                      color: Colors.redAccent, size: 36),
                  const SizedBox(height: 8),
                  Text(videoError!,
                      textAlign: TextAlign.center,
                      style:
                          const TextStyle(fontSize: 12, color: Colors.white70)),
                  const SizedBox(height: 10),
                  if (activeChannel != null)
                    ElevatedButton.icon(
                      onPressed: () =>
                          _playChannel(activeChannel!, sourceIndex: 0),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Coba Lagi'),
                    ),
                ],
              ),
            ),
          if (activeChannel != null)
            Positioned(
              left: 12,
              right: 12,
              bottom: 10,
              child: Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                        color: Colors.red,
                        borderRadius: BorderRadius.circular(4)),
                    child: const Text('LIVE',
                        style: TextStyle(
                            fontSize: 10, fontWeight: FontWeight.bold)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      activeChannel!.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        shadows: [Shadow(blurRadius: 4, color: Colors.black)],
                      ),
                    ),
                  ),
                  if (activeChannel!.sources.length > 1)
                    PopupMenuButton<int>(
                      initialValue: activeSourceIndex,
                      onSelected: (i) =>
                          _playChannel(activeChannel!, sourceIndex: i),
                      itemBuilder: (_) => List.generate(
                        activeChannel!.sources.length,
                        (i) => PopupMenuItem(
                            value: i, child: Text('Server ${i + 1}')),
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Text(
                          'Server ${activeSourceIndex + 1}/${activeChannel!.sources.length}',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                    ),
                  IconButton(
                    icon: Icon(
                      favorites.contains(activeChannel!.primaryKey)
                          ? Icons.star
                          : Icons.star_border,
                      color: Colors.amber,
                    ),
                    onPressed: () => _toggleFav(activeChannel!),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSidebar() {
    return Container(
      color: const Color(0xFF09090B),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: TextField(
              onChanged: (v) {
                searchQuery = v;
                _applyFilter();
              },
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Cari channel...',
                prefixIcon: const Icon(Icons.search, size: 18),
                isDense: true,
                filled: true,
                fillColor: const Color(0xFF18181B),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFF27272A)),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              itemCount: categories.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (context, i) {
                final cat = categories[i];
                final active = cat == activeCategory;
                return ChoiceChip(
                  label: Text(cat, style: const TextStyle(fontSize: 11)),
                  selected: active,
                  onSelected: (_) {
                    activeCategory = cat;
                    _applyFilter();
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: isLoadingList
                ? const Center(child: CircularProgressIndicator())
                : listError != null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('Error: $listError',
                                textAlign: TextAlign.center),
                            const SizedBox(height: 8),
                            ElevatedButton(
                              onPressed: _fetchAllPlaylists,
                              child: const Text('Muat Ulang'),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        itemCount: filteredChannels.length,
                        itemBuilder: (context, index) {
                          final ch = filteredChannels[index];
                          final isActive =
                              activeChannel?.primaryKey == ch.primaryKey;
                          final isFav = favorites.contains(ch.primaryKey);
                          return ListTile(
                            dense: true,
                            selected: isActive,
                            selectedTileColor:
                                const Color(0xFF06B6D4).withOpacity(0.15),
                            leading: ch.logo.isNotEmpty
                                ? Image.network(
                                    ch.logo,
                                    width: 36,
                                    height: 36,
                                    fit: BoxFit.contain,
                                    errorBuilder: (_, __, ___) =>
                                        const Icon(Icons.tv, size: 24),
                                  )
                                : const Icon(Icons.tv, size: 24),
                            title: Text(
                              ch.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: isActive
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                                fontSize: 13,
                              ),
                            ),
                            subtitle: Text(
                              ch.sources.length > 1
                                  ? '${ch.group} • ${ch.sources.length} Server'
                                  : ch.group,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 10, color: Colors.white54),
                            ),
                            trailing: IconButton(
                              icon: Icon(
                                isFav ? Icons.star : Icons.star_border,
                                size: 18,
                                color: isFav ? Colors.amber : Colors.white38,
                              ),
                              onPressed: () => _toggleFav(ch),
                            ),
                            onTap: () => _playChannel(ch, sourceIndex: 0),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF09090B),
        title: const Text('NusaStream TV',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        actions: [
          TextButton.icon(
            onPressed: _openEventsSheet,
            icon: const Icon(Icons.sports_soccer,
                size: 18, color: Color(0xFF22D3EE)),
            label: const Text('Event',
                style: TextStyle(color: Colors.white, fontSize: 12)),
          ),
          IconButton(
            tooltip: 'Kelola Playlist URL',
            icon: const Icon(Icons.playlist_add, size: 22),
            onPressed: _openManagePlaylistsDialog,
          ),
          IconButton(
            tooltip: 'Muat Ulang',
            icon: const Icon(Icons.refresh, size: 20),
            onPressed: _fetchAllPlaylists,
          ),
        ],
      ),
      body: isLandscape
          ? Row(
              children: [
                Expanded(flex: 7, child: _buildPlayer()),
                const VerticalDivider(width: 1, color: Color(0xFF27272A)),
                Expanded(flex: 3, child: _buildSidebar()),
              ],
            )
          : Column(
              children: [
                AspectRatio(aspectRatio: 16 / 9, child: _buildPlayer()),
                const Divider(height: 1, color: Color(0xFF27272A)),
                Expanded(child: _buildSidebar()),
              ],
            ),
    );
  }
}
