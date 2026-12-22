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

class Channel {
  final String id;
  final String name;
  final String logo;
  final String group;
  final String url;
  final String referer;
  final String origin;
  final String ua;

  Channel({
    required this.id,
    required this.name,
    required this.logo,
    required this.group,
    required this.url,
    required this.referer,
    required this.origin,
    required this.ua,
  });

  factory Channel.fromJson(Map<String, dynamic> j) => Channel(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? 'Channel').toString(),
        logo: (j['logo'] ?? '').toString(),
        group: (j['group'] ?? 'Lainnya').toString(),
        url: (j['url'] ?? '').toString(),
        referer: (j['referer'] ?? '').toString(),
        origin: (j['origin'] ?? '').toString(),
        ua: (j['ua'] ?? '').toString(),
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

  List<Channel> allChannels = [];
  List<Channel> filteredChannels = [];
  List<String> categories = ['Semua', 'Favorit'];
  Set<String> favorites = {};
  String activeCategory = 'Semua';
  String searchQuery = '';
  Channel? activeChannel;

  bool isLoadingList = true;
  String? listError;

  VideoPlayerController? _controller;
  bool isBufferingVideo = false;
  String? videoError;

  @override
  void initState() {
    super.initState();
    _loadPrefsAndPlaylist();
  }

  Future<void> _loadPrefsAndPlaylist() async {
    final prefs = await SharedPreferences.getInstance();
    favorites = (prefs.getStringList('ns_favs') ?? []).toSet();
    await _fetchPlaylist();
  }

  Future<void> _fetchPlaylist() async {
    setState(() {
      isLoadingList = true;
      listError = null;
    });
    try {
      final res = await http
          .get(Uri.parse(defaultPlaylistUrl))
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
      final data = jsonDecode(utf8.decode(res.bodyBytes));
      final list = (data['channels'] as List)
          .map((e) => Channel.fromJson(e as Map<String, dynamic>))
          .where((c) => c.url.isNotEmpty)
          .toList();

      final groupCount = <String, int>{};
      for (final c in list) {
        groupCount[c.group] = (groupCount[c.group] ?? 0) + 1;
      }
      final sortedGroups = groupCount.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));

      setState(() {
        allChannels = list;
        categories = [
          'Semua',
          'Favorit',
          ...sortedGroups.take(20).map((e) => e.key),
        ];
        isLoadingList = false;
      });
      _applyFilter();
      if (allChannels.isNotEmpty) {
        _playChannel(allChannels.first);
      }
    } catch (e) {
      setState(() {
        isLoadingList = false;
        listError = e.toString();
      });
    }
  }

  void _applyFilter() {
    final q = searchQuery.trim().toLowerCase();
    setState(() {
      filteredChannels = allChannels.where((ch) {
        if (activeCategory == 'Favorit' && !favorites.contains(ch.url)) {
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

  Future<void> _toggleFav(String url) async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      if (favorites.contains(url)) {
        favorites.remove(url);
      } else {
        favorites.add(url);
      }
    });
    await prefs.setStringList('ns_favs', favorites.toList());
    _applyFilter();
  }

  Future<void> _playChannel(Channel ch) async {
    setState(() {
      activeChannel = ch;
      isBufferingVideo = true;
      videoError = null;
    });

    final old = _controller;
    _controller = null;
    await old?.dispose();

    // Kirim header Referer / Origin / User-Agent langsung dari HP (bukan lewat proxy Cloudflare)
    final headers = <String, String>{};
    if (ch.ua.isNotEmpty) headers['User-Agent'] = ch.ua;
    if (ch.referer.isNotEmpty) headers['Referer'] = ch.referer;
    if (ch.origin.isNotEmpty) headers['Origin'] = ch.origin;

    try {
      final ctrl = VideoPlayerController.networkUrl(
        Uri.parse(ch.url),
        httpHeaders: headers,
      );
      _controller = ctrl;
      await ctrl.initialize();
      await ctrl.play();
      if (mounted) {
        setState(() {
          isBufferingVideo = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          isBufferingVideo = false;
          videoError = 'Gagal memutar ${ch.name}\n($e)';
        });
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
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
            const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: Color(0xFF06B6D4)),
                SizedBox(height: 10),
                Text('Memuat siaran...', style: TextStyle(fontSize: 12)),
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
                  Text(
                    videoError!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                  const SizedBox(height: 10),
                  if (activeChannel != null)
                    ElevatedButton.icon(
                      onPressed: () => _playChannel(activeChannel!),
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
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'LIVE',
                      style:
                          TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
                    ),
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
                  IconButton(
                    icon: Icon(
                      favorites.contains(activeChannel!.url)
                          ? Icons.star
                          : Icons.star_border,
                      color: Colors.amber,
                    ),
                    onPressed: () => _toggleFav(activeChannel!.url),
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
                hintText: 'Cari channel (SCTV, RCTI, Berita...)',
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
                            Text('Gagal memuat playlist: $listError',
                                textAlign: TextAlign.center),
                            const SizedBox(height: 8),
                            ElevatedButton(
                              onPressed: _fetchPlaylist,
                              child: const Text('Muat Ulang'),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        itemCount: filteredChannels.length,
                        itemBuilder: (context, index) {
                          final ch = filteredChannels[index];
                          final isActive = activeChannel?.url == ch.url;
                          final isFav = favorites.contains(ch.url);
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
                              ch.group,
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
                              onPressed: () => _toggleFav(ch.url),
                            ),
                            onTap: () => _playChannel(ch),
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
        title: const Text(
          'NusaStream TV',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Text(
                '${allChannels.length} ch',
                style: const TextStyle(fontSize: 11, color: Color(0xFF22D3EE)),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh, size: 20),
            onPressed: _fetchPlaylist,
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
