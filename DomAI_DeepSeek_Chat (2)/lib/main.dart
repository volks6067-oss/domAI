import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';

const String apiUrl = String.fromEnvironment(
  'DOMAI_API_URL',
  defaultValue: 'http://10.0.2.2:8000',
);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  runApp(DomAiApp(prefs: prefs));
}

class DomAiApp extends StatefulWidget {
  const DomAiApp({super.key, required this.prefs});
  final SharedPreferences prefs;

  @override
  State<DomAiApp> createState() => _DomAiAppState();
}

class _DomAiAppState extends State<DomAiApp> {
  late bool _dark = widget.prefs.getBool('darkMode') ?? true;
  late String? _wallpaper = widget.prefs.getString('wallpaperPath');

  Future<void> _setDark(bool value) async {
    setState(() => _dark = value);
    await widget.prefs.setBool('darkMode', value);
  }

  Future<void> _setWallpaper(String? path) async {
    setState(() => _wallpaper = path);
    if (path == null) {
      await widget.prefs.remove('wallpaperPath');
    } else {
      await widget.prefs.setString('wallpaperPath', path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF8A72D6),
      brightness: _dark ? Brightness.dark : Brightness.light,
    );
    return MaterialApp(
      title: 'ДомAI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor:
            _dark ? const Color(0xFF11121A) : const Color(0xFFF4F2F8),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          elevation: 0,
          centerTitle: false,
        ),
      ),
      home: DomAiShell(
        dark: _dark,
        wallpaperPath: _wallpaper,
        onThemeChanged: _setDark,
        onWallpaperChanged: _setWallpaper,
      ),
    );
  }
}

class DomAiShell extends StatefulWidget {
  const DomAiShell({
    super.key,
    required this.dark,
    required this.wallpaperPath,
    required this.onThemeChanged,
    required this.onWallpaperChanged,
  });
  final bool dark;
  final String? wallpaperPath;
  final ValueChanged<bool> onThemeChanged;
  final ValueChanged<String?> onWallpaperChanged;

  @override
  State<DomAiShell> createState() => _DomAiShellState();
}

class _DomAiShellState extends State<DomAiShell> {
  int _index = 0;
  bool _chatOpen = false;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final page = _chatOpen
        ? ChatPage(onBack: () => setState(() => _chatOpen = false))
        : switch (_index) {
            0 => HomePage(onOpenChat: () => setState(() => _chatOpen = true)),
            1 => const HistoryPage(),
            2 => const PlansPage(),
            _ => ProfilePage(
                dark: widget.dark,
                onThemeChanged: widget.onThemeChanged,
                wallpaperPath: widget.wallpaperPath,
                onWallpaperChanged: widget.onWallpaperChanged,
              ),
          };

    return Stack(
      fit: StackFit.expand,
      children: [
        if (widget.wallpaperPath != null &&
            !kIsWeb &&
            File(widget.wallpaperPath!).existsSync())
          Image.file(File(widget.wallpaperPath!), fit: BoxFit.cover),
        if (widget.wallpaperPath != null)
          Container(color: Theme.of(context).scaffoldBackgroundColor.withOpacity(.48)),
        SafeArea(
          child: wide
              ? Row(
                  children: [
                    if (!_chatOpen)
                      NavigationRail(
                        selectedIndex: _index,
                        onDestinationSelected: (v) => setState(() => _index = v),
                        labelType: NavigationRailLabelType.all,
                        destinations: const [
                          NavigationRailDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: Text('Главная')),
                          NavigationRailDestination(icon: Icon(Icons.history), label: Text('История')),
                          NavigationRailDestination(icon: Icon(Icons.workspace_premium_outlined), label: Text('Тарифы')),
                          NavigationRailDestination(icon: Icon(Icons.person_outline), label: Text('Профиль')),
                        ],
                      ),
                    if (!_chatOpen) const VerticalDivider(width: 1),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 320),
                        child: KeyedSubtree(key: ValueKey('$_index-$_chatOpen'), child: page),
                      ),
                    ),
                  ],
                )
              : Column(
                  children: [
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 320),
                        child: KeyedSubtree(key: ValueKey('$_index-$_chatOpen'), child: page),
                      ),
                    ),
                    if (!_chatOpen)
                      NavigationBar(
                        selectedIndex: _index,
                        onDestinationSelected: (v) => setState(() => _index = v),
                        destinations: const [
                          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Главная'),
                          NavigationDestination(icon: Icon(Icons.history), label: 'История'),
                          NavigationDestination(icon: Icon(Icons.workspace_premium_outlined), label: 'Тарифы'),
                          NavigationDestination(icon: Icon(Icons.person_outline), label: 'Профиль'),
                        ],
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.onBack});
  final VoidCallback onBack;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final List<Map<String, String>> _messages = [];
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _messages.add({'role': 'user', 'content': text});
      _controller.clear();
      _sending = true;
    });
    _scrollToBottom();

    try {
      final recent = _messages.length > 20
          ? _messages.sublist(_messages.length - 20)
          : _messages;
      final response = await http.post(
        Uri.parse('$apiUrl/api/chat'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'messages': recent}),
      );
      if (response.statusCode != 200) {
        final body = jsonDecode(response.body);
        throw Exception(body['detail'] ?? 'Ошибка сервера (${response.statusCode})');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      setState(() => _messages.add({
        'role': 'assistant',
        'content': data['reply']?.toString() ?? 'Пустой ответ от ИИ',
      }));
    } catch (e) {
      setState(() => _messages.add({
        'role': 'assistant',
        'content': 'Не удалось получить ответ: ${e.toString().replaceFirst('Exception: ', '')}\n\nПроверь, что сервер ДомAI запущен и адрес подключения указан правильно.',
      }));
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _scrollToBottom();
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
          child: Row(children: [
            IconButton(onPressed: widget.onBack, icon: const Icon(Icons.arrow_back)),
            const Expanded(child: Text('Чат ДомAI', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
            const Icon(Icons.auto_awesome, color: Color(0xFF9A83E8)),
          ]),
        ),
        Expanded(
          child: _messages.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.chat_bubble_outline, size: 48, color: colors.primary),
                        const SizedBox(height: 12),
                        const Text('Привет! Я ДомAI.', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Text('Напиши вопрос — я передам его ИИ.', style: TextStyle(color: colors.onSurfaceVariant)),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(16),
                  itemCount: _messages.length + (_sending ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (_sending && index == _messages.length) {
                      return const Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(padding: EdgeInsets.all(12), child: Text('ДомAI печатает…')),
                      );
                    }
                    final message = _messages[index];
                    final isUser = message['role'] == 'user';
                    return Align(
                      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 680),
                        margin: const EdgeInsets.symmetric(vertical: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
                        decoration: BoxDecoration(
                          color: isUser ? colors.primaryContainer : colors.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: SelectableText(message['content'] ?? ''),
                      ),
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _controller,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(
                  hintText: 'Напиши сообщение…',
                  filled: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: _sending ? null : _send,
              icon: const Icon(Icons.send_rounded),
              tooltip: 'Отправить',
            ),
          ]),
        ),
      ],
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.onOpenChat});
  final VoidCallback onOpenChat;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
      children: [
        Row(
          children: [
            Container(
              width: 46, height: 46,
              decoration: BoxDecoration(color: color.primaryContainer, borderRadius: BorderRadius.circular(15)),
              child: Icon(Icons.auto_awesome, color: color.onPrimaryContainer),
            ),
            const SizedBox(width: 12),
            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('ДомAI', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
              Text('Твой помощник на каждый день'),
            ])),
            IconButton(onPressed: () {}, icon: const Icon(Icons.notifications_none_rounded)),
          ],
        ),
        const SizedBox(height: 24),
        Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onOpenChat,
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Привет!', style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Text('О чём поговорим сегодня?', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 22),
                Row(children: [
                  Expanded(child: Text('Открой чат и задай любой вопрос', style: TextStyle(color: color.onSurfaceVariant))),
                  FilledButton.icon(onPressed: onOpenChat, icon: const Icon(Icons.arrow_forward), label: const Text('Начать')),
                ]),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 22),
        Text('Быстрый доступ', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        GridView.count(
          crossAxisCount: MediaQuery.sizeOf(context).width > 900 ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.55,
          children: const [
            _FeatureTile(icon: Icons.chat_bubble_outline, title: 'Умный чат', subtitle: 'Вопросы и идеи'),
            _FeatureTile(icon: Icons.photo_outlined, title: 'Фото', subtitle: 'Разбор изображений'),
            _FeatureTile(icon: Icons.description_outlined, title: 'Файлы', subtitle: 'Документы и PDF'),
            _FeatureTile(icon: Icons.school_outlined, title: 'Обучение', subtitle: 'Объяснения и практика'),
          ],
        ),
        const SizedBox(height: 18),
        Card(child: ListTile(
          leading: const Icon(Icons.workspace_premium_outlined),
          title: const Text('Тариф Free'),
          subtitle: const Text('Лимит: 200 запросов в сутки'),
        )),
      ],
    );
  }
}

class _FeatureTile extends StatelessWidget {
  const _FeatureTile({required this.icon, required this.title, required this.subtitle});
  final IconData icon;
  final String title;
  final String subtitle;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, size: 25, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 10),
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
      ]),
    ),
  );
}

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key});
  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      Text('История', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 12),
      const Card(child: ListTile(leading: Icon(Icons.chat_bubble_outline), title: Text('Новый разговор'), subtitle: Text('История пока хранится только в текущем чате'))),
    ],
  );
}

class PlansPage extends StatelessWidget {
  const PlansPage({super.key});
  @override
  Widget build(BuildContext context) {
    final plans = [('Free', '0 ₽', '200 запросов/сутки'), ('Plus', '149 ₽', '500 запросов/сутки'), ('Plus+', '299 ₽', '1000 запросов/сутки'), ('Premium', '599 ₽', '5000 запросов/сутки')];
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Тарифы', style: Theme.of(context).textTheme.headlineMedium),
        const Text('Выбери подходящий вариант. Оплата пока не подключена.'),
        const SizedBox(height: 12),
        for (final p in plans)
          Card(child: ListTile(
            leading: const Icon(Icons.stars_outlined),
            title: Text(p.$1, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(p.$3),
            trailing: Text(p.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
          )),
      ],
    );
  }
}

class ProfilePage extends StatelessWidget {
  const ProfilePage({
    super.key,
    required this.dark,
    required this.onThemeChanged,
    required this.wallpaperPath,
    required this.onWallpaperChanged,
  });
  final bool dark;
  final ValueChanged<bool> onThemeChanged;
  final String? wallpaperPath;
  final ValueChanged<String?> onWallpaperChanged;

  Future<void> _pickWallpaper(BuildContext context) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
      withData: false,
    );
    if (result == null || result.files.single.path == null) return;
    onWallpaperChanged(result.files.single.path);
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      Text('Профиль', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 18),
      Card(child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(children: [
          CircleAvatar(radius: 38, backgroundColor: Theme.of(context).colorScheme.primaryContainer, child: const Icon(Icons.person, size: 42)),
          const SizedBox(height: 10),
          const Text('Пользователь ДомAI', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const Text('ID: будет назначен после регистрации'),
        ]),
      )),
      const SizedBox(height: 12),
      Card(child: SwitchListTile(
        secondary: const Icon(Icons.dark_mode_outlined),
        title: const Text('Тёмная тема'),
        value: dark,
        onChanged: onThemeChanged,
      )),
      Card(child: ListTile(
        leading: const Icon(Icons.wallpaper_outlined),
        title: const Text('Мои обои'),
        subtitle: Text(wallpaperPath == null ? 'Выбрать фото из галереи или файлов' : 'Собственное изображение выбрано'),
        trailing: const Icon(Icons.add_photo_alternate_outlined),
        onTap: () => _pickWallpaper(context),
      )),
      if (wallpaperPath != null)
        Card(child: ListTile(
          leading: const Icon(Icons.image_outlined),
          title: const Text('Убрать свои обои'),
          onTap: () => onWallpaperChanged(null),
        )),
      const Card(child: ListTile(leading: Icon(Icons.settings_outlined), title: Text('Настройки аккаунта'))),
    ],
  );
}
