import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../services/api_service.dart';
import '../widgets/ui.dart';

class DriverDocumentsScreen extends StatefulWidget {
  final Map<String, dynamic>? profile;

  const DriverDocumentsScreen({super.key, this.profile});

  @override
  State<DriverDocumentsScreen> createState() => _DriverDocumentsScreenState();
}

class _DriverDocumentsScreenState extends State<DriverDocumentsScreen> {
  final ApiService apiService = ApiService();
  late Future<Map<String, dynamic>?> profileFuture;

  @override
  void initState() {
    super.initState();
    profileFuture = _load();
  }

  Future<Map<String, dynamic>?> _load() {
    if (widget.profile != null) return Future.value(widget.profile);
    final token = ApiService.authToken;
    if (token == null || token.isEmpty) return Future.value(null);
    return apiService.getDriverProfile(token);
  }

  // Document type → display label
  static const _docLabels = {
    'AADHAAR': 'Aadhaar Card',
    'AADHAR': 'Aadhaar Card',
    'LICENSE': 'Driving License',
    'RC': 'Registration Certificate (RC)',
    'PAN': 'PAN Card',
    'INSURANCE': 'Vehicle Insurance',
    'PUC': 'PUC Certificate',
  };

  // Document type → icon
  static const _docIcons = {
    'AADHAAR': Icons.contact_page_outlined,
    'AADHAR': Icons.contact_page_outlined,
    'LICENSE': Icons.badge_outlined,
    'RC': Icons.article_outlined,
    'PAN': Icons.credit_card_outlined,
    'INSURANCE': Icons.shield_outlined,
    'PUC': Icons.eco_outlined,
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: const DriverAppBar(title: "Documents", showBack: true),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: () async {
            final future = _load();
            setState(() {
              profileFuture = future;
            });
            await future;
          },
          child: FutureBuilder<Map<String, dynamic>?>(
            future: profileFuture,
            builder: (context, snapshot) {
              final rawDocs = snapshot.data?['documents'];
              final documents = rawDocs is List
                  ? rawDocs
                        .whereType<Map>()
                        .map((d) => Map<String, dynamic>.from(d))
                        .toList()
                  : <Map<String, dynamic>>[];

              final approved = documents
                  .where(
                    (d) => d['status']?.toString().toUpperCase() == 'APPROVED',
                  )
                  .length;
              final pending = documents.length - approved;
              final isLoading =
                  snapshot.connectionState == ConnectionState.waiting;

              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                children: [
                  _hero(approved: approved, pending: pending),

                  const SizedBox(height: 26),

                  if (isLoading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 40),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: AppColors.primary,
                        ),
                      ),
                    )
                  else if (documents.isEmpty)
                    _emptyState()
                  else ...[
                    const Text(
                      "Your Documents",
                      style: TextStyle(
                        color: AppColors.dark,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (final doc in documents) ...[
                      _documentTile(doc),
                      const SizedBox(height: 12),
                    ],
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _hero({required int approved, required int pending}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.navy,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            height: 52,
            width: 52,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.description_rounded,
              color: AppColors.primary,
              size: 27,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  "Verification Documents",
                  style: TextStyle(
                    color: AppColors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  "$approved approved · $pending pending",
                  style: TextStyle(
                    color: AppColors.white.withValues(alpha: .72),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _documentTile(Map<String, dynamic> doc) {
    final type = doc['documentType']?.toString().toUpperCase() ?? '';
    final status = doc['status']?.toString() ?? 'PENDING';
    final isLocked = doc['isLocked'] == true;
    final verifiedAt = doc['verifiedAt']?.toString() ?? '';
    final files = doc['files'] is List ? doc['files'] as List : [];

    final upper = status.toUpperCase();
    final isApproved = upper == 'APPROVED';
    final isPending = upper == 'PENDING';

    final color = isApproved
        ? AppColors.green
        : isPending
        ? AppColors.primaryDark
        : AppColors.red;

    final label = _docLabels[type] ?? (type.isEmpty ? 'Document' : type);
    final icon = _docIcons[type] ?? Icons.description_outlined;

    String verifiedDateStr = '';
    if (verifiedAt.isNotEmpty) {
      final dt = DateTime.tryParse(verifiedAt)?.toLocal();
      if (dt != null) {
        verifiedDateStr =
            "${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}";
      }
    }

    final hasFiles = files.isNotEmpty;

    return Material(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: hasFiles ? () => _openDocumentPreview(label, files) : null,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.line),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(
                  color: AppColors.navy,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: AppColors.white, size: 20),
              ),

              const SizedBox(width: 12),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.dark,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        "${files.length} file${files.length == 1 ? '' : 's'}",
                        if (verifiedDateStr.isNotEmpty)
                          "Verified $verifiedDateStr",
                        if (isLocked) "Locked by admin",
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 8),

              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      upper,
                      style: TextStyle(
                        color: color,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (hasFiles) ...[
                    const SizedBox(height: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: const [
                        Icon(
                          Icons.remove_red_eye_outlined,
                          size: 14,
                          color: AppColors.primaryDark,
                        ),
                        SizedBox(width: 3),
                        Text(
                          'View',
                          style: TextStyle(
                            color: AppColors.primaryDark,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openDocumentPreview(String title, List files) {
    final resolvedFiles = files
        .whereType<Map>()
        .map((f) => Map<String, dynamic>.from(f))
        .toList();
    if (resolvedFiles.isEmpty) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            _DocumentPreviewScreen(title: title, files: resolvedFiles),
      ),
    );
  }

  Widget _emptyState() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 44),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: AppColors.grey,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.folder_off_rounded,
              size: 32,
              color: AppColors.hint,
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            "No documents uploaded yet",
            style: TextStyle(
              color: AppColors.dark,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            "Your verification documents will appear here.",
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 13,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

class _DocumentPreviewScreen extends StatefulWidget {
  final String title;
  final List<Map<String, dynamic>> files;

  const _DocumentPreviewScreen({required this.title, required this.files});

  @override
  State<_DocumentPreviewScreen> createState() => _DocumentPreviewScreenState();
}

class _DocumentPreviewScreenState extends State<_DocumentPreviewScreen> {
  final _controller = PageController();
  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.files.length;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (total > 1)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(
                child: Text(
                  '${_index + 1} / $total',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: total,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (context, i) => _DocumentPage(file: widget.files[i]),
      ),
      bottomNavigationBar: total > 1
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(total, (i) {
                    final active = i == _index;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: active ? 18 : 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: active ? AppColors.primary : Colors.white30,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    );
                  }),
                ),
              ),
            )
          : null,
    );
  }
}

class _DocumentPage extends StatelessWidget {
  final Map<String, dynamic> file;

  const _DocumentPage({required this.file});

  @override
  Widget build(BuildContext context) {
    final url = ApiService.uploadedFileUrl(file['url']);
    final mimeType = file['mimeType']?.toString() ?? '';
    final isImage =
        mimeType.startsWith('image/') ||
        file['type']?.toString().toUpperCase() == 'IMAGE';

    if (url.isEmpty || !isImage) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.insert_drive_file_rounded,
              color: Colors.white54,
              size: 56,
            ),
            const SizedBox(height: 12),
            Text(
              mimeType.isEmpty ? 'Preview not available' : mimeType,
              style: const TextStyle(color: Colors.white70),
            ),
          ],
        ),
      );
    }

    return InteractiveViewer(
      minScale: 1,
      maxScale: 4,
      child: Center(
        child: Image.network(
          url,
          fit: BoxFit.contain,
          loadingBuilder: (context, child, progress) {
            if (progress == null) return child;
            final total = progress.expectedTotalBytes;
            return CircularProgressIndicator(
              color: AppColors.primary,
              value: total == null
                  ? null
                  : progress.cumulativeBytesLoaded / total,
            );
          },
          errorBuilder: (_, _, _) => const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.broken_image_rounded, color: Colors.white54, size: 56),
              SizedBox(height: 12),
              Text(
                'Could not load image',
                style: TextStyle(color: Colors.white70),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
