import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BasharDownloaderApp());
}

enum SocialPlatform {
  tiktok('تيك توك', Icons.music_video_rounded, ['tiktok.com', 'vm.tiktok.com', 'vt.tiktok.com']),
  instagram('إنستغرام', Icons.camera_alt_rounded, ['instagram.com', 'instagr.am']),
  facebook('فيسبوك', Icons.facebook_rounded, ['facebook.com', 'fb.watch', 'fb.com']),
  xPlatform('إكس', Icons.alternate_email_rounded, ['x.com', 'twitter.com']),
  youtube('يوتيوب', Icons.play_circle_rounded, ['youtube.com', 'youtu.be']);

  final String label;
  final IconData icon;
  final List<String> hosts;
  const SocialPlatform(this.label, this.icon, this.hosts);
}

class DownloadedClip {
  final String id;
  final SocialPlatform platform;
  final String sourceUrl;
  final File file;
  final int sizeBytes;
  bool selectedForZip;

  DownloadedClip({
    required this.id,
    required this.platform,
    required this.sourceUrl,
    required this.file,
    required this.sizeBytes,
    this.selectedForZip = true,
  });
}

class BasharDownloaderApp extends StatelessWidget {
  const BasharDownloaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'محمّل الفيديوهات - BASHAR',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF0F766E),
        brightness: Brightness.light,
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  SocialPlatform _selectedPlatform = SocialPlatform.tiktok;
  final TextEditingController _urlController = TextEditingController();
  final Map<SocialPlatform, List<DownloadedClip>> _clipsByPlatform = {
    for (final p in SocialPlatform.values) p: <DownloadedClip>[],
  };

  bool _isDownloading = false;
  bool _isZipping = false;
  String? _statusMessage;
  bool _isErrorStatus = false;

  static const String _whatsappNumber = '967773332124';
  static const String _instagramUrl = 'https://www.instagram.com/sjn5t?gwpx=OTA0N2N1c250dGU3';

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<bool> _hasInternetConnection() async {
    try {
      final result = await InternetAddress.lookup('example.com').timeout(
        const Duration(seconds: 5),
      );
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  bool _matchesPlatform(Uri uri, SocialPlatform platform) {
    final host = uri.host.toLowerCase();
    return platform.hosts.any((h) => host == h || host.endsWith('.$h'));
  }

  bool _isDirectVideoUrl(Uri uri) {
    final path = uri.path.toLowerCase();
    return path.endsWith('.mp4') ||
        path.endsWith('.mov') ||
        path.endsWith('.webm') ||
        path.endsWith('.mkv') ||
        path.endsWith('.m4v');
  }

  Future<void> _downloadVideo() async {
    final rawUrl = _urlController.text.trim();
    if (rawUrl.isEmpty) {
      _setStatus('أدخل رابط الفيديو أولًا.', isError: true);
      return;
    }

    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !uri.hasScheme || (!uri.isScheme('http') && !uri.isScheme('https'))) {
      _setStatus('صيغة الرابط غير صحيحة. يجب أن يبدأ بـ http أو https.', isError: true);
      return;
    }

    if (!_matchesPlatform(uri, _selectedPlatform) && !_isDirectVideoUrl(uri)) {
      _setStatus(
        'الرابط لا يطابق منصة ${_selectedPlatform.label} وليس ملف فيديو مباشرًا.',
        isError: true,
      );
      return;
    }

    setState(() {
      _isDownloading = true;
      _statusMessage = 'جاري التحقق من الاتصال وتحميل الفيديو...';
      _isErrorStatus = false;
    });

    try {
      final online = await _hasInternetConnection();
      if (!online) {
        _setStatus('لا يوجد اتصال بالإنترنت. تحقق من الشبكة وحاول مرة أخرى.', isError: true);
        return;
      }

      final client = http.Client();
      try {
        final request = http.Request('GET', uri)
          ..headers.addAll({
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36',
            'Accept': '*/*',
          });

        final streamedResponse = await client
            .send(request)
            .timeout(const Duration(seconds: 30));

        if (streamedResponse.statusCode < 200 || streamedResponse.statusCode >= 300) {
          _setStatus(
            'تعذّر تنزيل الملف من الرابط (رمز الحالة ${streamedResponse.statusCode}). قد يتطلب الرابط ملف فيديو مباشرًا أو خدمة استخراج خارجية.',
            isError: true,
          );
          return;
        }

        final contentType = (streamedResponse.headers['content-type'] ?? '').toLowerCase();
        if (contentType.contains('text/html') && !_isDirectVideoUrl(uri)) {
          _setStatus(
            'هذا الرابط يفتح صفحة ويب للمنصة وليس ملف فيديو مباشرًا بدون علامة مائية.',
            isError: true,
          );
          return;
        }

        final bytesBuilder = BytesBuilder(copy: false);
        int totalBytes = 0;
        const int maxBytes = 250 * 1024 * 1024;

        await for (final chunk in streamedResponse.stream) {
          totalBytes += chunk.length;
          if (totalBytes > maxBytes) {
            _setStatus('حجم الملف كبير جدًا (أكبر من 250 ميجابايت).', isError: true);
            return;
          }
          bytesBuilder.add(chunk);
        }

        final bytes = bytesBuilder.takeBytes();
        if (bytes.isEmpty) {
          _setStatus('الملف المحمّل فارغ.', isError: true);
          return;
        }

        final docsDir = await getApplicationDocumentsDirectory();
        final platformFolder = Directory(
          '${docsDir.path}/downloads/${_selectedPlatform.name}',
        );
        if (!await platformFolder.exists()) {
          await platformFolder.create(recursive: true);
        }

        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final extension = _resolveExtension(uri, contentType);
        final fileName = '${_selectedPlatform.name}_$timestamp$extension';
        final outputFile = File('${platformFolder.path}/$fileName');
        await outputFile.writeAsBytes(bytes, flush: true);

        final clip = DownloadedClip(
          id: '$timestamp',
          platform: _selectedPlatform,
          sourceUrl: rawUrl,
          file: outputFile,
          sizeBytes: bytes.length,
          selectedForZip: true,
        );

        setState(() {
          _clipsByPlatform[_selectedPlatform]!.insert(0, clip);
          _urlController.clear();
          _statusMessage = 'تم تحميل "$fileName" بنجاح.';
          _isErrorStatus = false;
        });
      } finally {
        client.close();
      }
    } on TimeoutException {
      _setStatus('انتهت مهلة الاتصال أثناء التحميل.', isError: true);
    } on SocketException {
      _setStatus('خطأ في الشبكة أثناء الاتصال بالرابط.', isError: true);
    } catch (e) {
      _setStatus('حدث خطأ أثناء التحميل: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _isDownloading = false;
        });
      }
    }
  }

  String _resolveExtension(Uri uri, String contentType) {
    final path = uri.path.toLowerCase();
    for (final ext in ['.mp4', '.mov', '.webm', '.mkv', '.m4v']) {
      if (path.endsWith(ext)) return ext;
    }
    if (contentType.contains('webm')) return '.webm';
    if (contentType.contains('quicktime') || contentType.contains('mov')) return '.mov';
    return '.mp4';
  }

  Future<void> _createAndShareZip() async {
    final currentList = _clipsByPlatform[_selectedPlatform] ?? const <DownloadedClip>[];
    final selectedClips = currentList.where((c) => c.selectedForZip).toList();

    if (selectedClips.isEmpty) {
      _setStatus('اختر فيديو واحدًا على الأقل من ${_selectedPlatform.label} لتحويله إلى ZIP.', isError: true);
      return;
    }

    setState(() {
      _isZipping = true;
      _statusMessage = 'جاري ضغط الملفات إلى ZIP...';
      _isErrorStatus = false;
    });

    try {
      final encoder = ZipEncoder();
      final archive = Archive();

      for (final clip in selectedClips) {
        if (await clip.file.exists()) {
          final data = await clip.file.readAsBytes();
          final name = clip.file.uri.pathSegments.last;
          archive.addFile(ArchiveFile(name, data.length, data));
        }
      }

      if (archive.isEmpty) {
        _setStatus('لم يتم العثور على ملفات صالحة للضغط.', isError: true);
        return;
      }

      final zipBytes = encoder.encode(archive);
      if (zipBytes == null || zipBytes.isEmpty) {
        _setStatus('فشل إنشاء ملف ZIP.', isError: true);
        return;
      }

      final tempDir = await getTemporaryDirectory();
      final zipFile = File(
        '${tempDir.path}/${_selectedPlatform.name}_videos_${DateTime.now().millisecondsSinceEpoch}.zip',
      );
      await zipFile.writeAsBytes(zipBytes, flush: true);

      _setStatus('تم إنشاء ملف ZIP: ${zipFile.uri.pathSegments.last}', isError: false);

      await Share.shareXFiles(
        [XFile(zipFile.path)],
        text: 'ملف ZIP لفيديوهات ${_selectedPlatform.label} - BASHAR',
      );
    } catch (e) {
      _setStatus('خطأ أثناء إنشاء ملف ZIP: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _isZipping = false;
        });
      }
    }
  }

  Future<void> _deleteClip(DownloadedClip clip) async {
    try {
      if (await clip.file.exists()) {
        await clip.file.delete();
      }
      setState(() {
        _clipsByPlatform[clip.platform]?.removeWhere((item) => item.id == clip.id);
        _statusMessage = 'تم حذف الملف.';
        _isErrorStatus = false;
      });
    } catch (e) {
      _setStatus('تعذّر حذف الملف: $e', isError: true);
    }
  }

  Future<void> _openContact(Uri uri) async {
    try {
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched) {
        _setStatus('تعذّر فتح رابط التواصل.', isError: true);
      }
    } catch (_) {
      _setStatus('تعذّر فتح رابط التواصل.', isError: true);
    }
  }

  void _setStatus(String message, {required bool isError}) {
    if (!mounted) return;
    setState(() {
      _statusMessage = message;
      _isErrorStatus = isError;
    });
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final platformClips = _clipsByPlatform[_selectedPlatform] ?? const <DownloadedClip>[];

    return Scaffold(
      appBar: AppBar(
        title: const Text('محمّل الفيديوهات'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 54,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                scrollDirection: Axis.horizontal,
                itemCount: SocialPlatform.values.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final platform = SocialPlatform.values[index];
                  final isSelected = platform == _selectedPlatform;
                  return ChoiceChip(
                    avatar: Icon(platform.icon, size: 18),
                    label: Text('${platform.label} (${_clipsByPlatform[platform]!.length})'),
                    selected: isSelected,
                    onSelected: (_) {
                      setState(() {
                        _selectedPlatform = platform;
                        _statusMessage = null;
                      });
                    },
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Card(
                elevation: 0,
                color: colorScheme.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _urlController,
                        textDirection: TextDirection.ltr,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(
                          labelText: 'رابط فيديو ${_selectedPlatform.label}',
                          hintText: 'https://...',
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.link_rounded),
                          suffixIcon: _urlController.text.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.clear_rounded),
                                  onPressed: () {
                                    setState(() {
                                      _urlController.clear();
                                    });
                                  },
                                ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _isDownloading ? null : _downloadVideo,
                              icon: _isDownloading
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.download_rounded),
                              label: Text(_isDownloading ? 'جاري التحميل...' : 'تحميل الفيديو'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: _isZipping || platformClips.isEmpty ? null : _createAndShareZip,
                            icon: _isZipping
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.folder_zip_rounded),
                            label: const Text('تحويل ZIP'),
                          ),
                        ],
                      ),
                      if (_statusMessage != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _statusMessage!,
                          style: TextStyle(
                            color: _isErrorStatus ? colorScheme.error : colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: platformClips.isEmpty
                  ? Center(
                      child: Text(
                        'لا توجد فيديوهات محمّلة في قسم ${_selectedPlatform.label} بعد.',
                        style: TextStyle(color: colorScheme.onSurfaceVariant),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      itemCount: platformClips.length,
                      itemBuilder: (context, index) {
                        final clip = platformClips[index];
                        final fileName = clip.file.uri.pathSegments.last;
                        return Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: Checkbox(
                              value: clip.selectedForZip,
                              onChanged: (val) {
                                setState(() {
                                  clip.selectedForZip = val ?? false;
                                });
                              },
                            ),
                            title: Text(fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(
                              '${_formatSize(clip.sizeBytes)} • ${clip.sourceUrl}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: IconButton(
                              icon: Icon(Icons.delete_outline_rounded, color: colorScheme.error),
                              onPressed: () => _deleteClip(clip),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
                border: Border(top: BorderSide(color: colorScheme.outlineVariant)),
              ),
              child: Column(
                children: [
                  const Text(
                    'تطوير وبرمجة BASHAR',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _openContact(Uri.parse('https://wa.me/$_whatsappNumber')),
                          icon: const Icon(Icons.chat_rounded),
                          label: const Text('واتساب'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _openContact(Uri.parse(_instagramUrl)),
                          icon: const Icon(Icons.camera_alt_outlined),
                          label: const Text('إنستغرام'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
