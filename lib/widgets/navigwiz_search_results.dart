import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/ai_service.dart';
import '../services/browser_service.dart';
import 'markdown_body.dart';

class NavigwizSearchResults extends StatefulWidget {
  final String query;

  const NavigwizSearchResults({
    super.key,
    required this.query,
  });

  @override
  State<NavigwizSearchResults> createState() => _NavigwizSearchResultsState();
}

class _NavigwizSearchResultsState extends State<NavigwizSearchResults> {
  SearchResponse? _searchResponse;
  bool _isLoading = true;
  bool _isAiLoading = false;
  String? _searchError;
  int _elapsedSeconds = 0;
  Timer? _elapsedTimer;

  @override
  void initState() {
    super.initState();
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && (_isLoading || _isAiLoading)) {
        setState(() => _elapsedSeconds++);
      }
    });
    _performSearch();
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    super.dispose();
  }

  Future<void> _performSearch() async {
    final aiService = Provider.of<AIService>(context, listen: false);
    if (mounted) {
      setState(() {
        _isLoading = true;
        _isAiLoading = false;
        _searchError = null;
        _elapsedSeconds = 0;
      });
    }
    final startedAt = DateTime.now();

    // Categories fetch independently in the background and enrich the page
    // as soon as they arrive; they never block the main web results.
    final imagesFuture = aiService
        .searchImages(widget.query)
        .timeout(const Duration(seconds: 3), onTimeout: () => const <SearchResult>[])
        .catchError((_) => const <SearchResult>[]);
    final videosFuture = aiService
        .searchByCategory(widget.query, 'videos')
        .timeout(const Duration(seconds: 3), onTimeout: () => const <SearchResult>[])
        .catchError((_) => const <SearchResult>[]);
    final newsFuture = aiService
        .searchByCategory(widget.query, 'news')
        .timeout(const Duration(seconds: 3), onTimeout: () => const <SearchResult>[])
        .catchError((_) => const <SearchResult>[]);

    List<SearchResult> webResults = const <SearchResult>[];
    String? error;
    try {
      webResults = await aiService
          .searchWeb(widget.query, forceRefresh: true)
          .timeout(const Duration(seconds: 7));
    } catch (e) {
      error = 'The search took too long or could not reach the network.';
    }
    if (!mounted) return;
    final tookMs = DateTime.now().difference(startedAt).inMilliseconds;
    setState(() {
      _isLoading = false;
      _searchError = (webResults.isEmpty && error != null) ? error : null;
      _searchResponse = SearchResponse(
        aiAnswer: '',
        results: webResults,
        suggestions: _suggestionsFor(webResults),
        resultCount: webResults.length,
        searchTime: '${tookMs}ms',
      );
      _isAiLoading = webResults.isNotEmpty;
    });

    // Merge category results when ready without touching the main list.
    unawaited(imagesFuture.then((list) => _mergeCategory(images: list)));
    unawaited(videosFuture.then((list) => _mergeCategory(videos: list)));
    unawaited(newsFuture.then((list) => _mergeCategory(news: list)));

    if (webResults.isEmpty) {
      if (mounted) setState(() => _isAiLoading = false);
      return;
    }

    // Honest AI Overview: request only the summary over the results already
    // on screen, with a bounded timeout so it can never spin forever.
    try {
      final answer = await aiService
          .getAiAnswerForSearch(webResults, widget.query)
          .timeout(const Duration(seconds: 24), onTimeout: () => '');
      if (!mounted) return;
      setState(() {
        _isAiLoading = false;
        final trimmed = answer.trim();
        if (trimmed.isNotEmpty) {
          _setAiAnswer(trimmed);
        }
      });
    } catch (_) {
      if (mounted) setState(() => _isAiLoading = false);
    }
  }

  List<String> _suggestionsFor(List<SearchResult> results) {
    final out = <String>[];
    for (final r in results.take(6)) {
      final title = r.title.trim();
      if (title.isNotEmpty &&
          title.toLowerCase() != widget.query.trim().toLowerCase()) {
        out.add(title);
        if (out.length >= 3) break;
      }
    }
    return out;
  }

  void _mergeCategory({
    List<SearchResult>? images,
    List<SearchResult>? videos,
    List<SearchResult>? news,
  }) {
    if (!mounted) return;
    final cur = _searchResponse;
    if (cur == null) return;
    setState(() {
      _searchResponse = SearchResponse(
        aiAnswer: cur.aiAnswer,
        results: cur.results,
        imageResults: images ?? cur.imageResults,
        videoResults: videos ?? cur.videoResults,
        bookResults: cur.bookResults,
        newsResults: news ?? cur.newsResults,
        suggestions: cur.suggestions,
        infoboxes: cur.infoboxes,
        answers: cur.answers,
        resultCount: cur.resultCount,
        searchTime: cur.searchTime,
      );
    });
  }

  void _setAiAnswer(String answer) {
    final cur = _searchResponse;
    if (cur == null) return;
    _searchResponse = SearchResponse(
      aiAnswer: answer,
      results: cur.results,
      imageResults: cur.imageResults,
      videoResults: cur.videoResults,
      newsResults: cur.newsResults,
      bookResults: cur.bookResults,
      suggestions: cur.suggestions,
      infoboxes: cur.infoboxes,
      answers: cur.answers,
      resultCount: cur.resultCount,
      searchTime: cur.searchTime,
    );
  }

  void _openUrl(String url) {
    Provider.of<BrowserService>(context, listen: false).navigateToUrl(url);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      color: theme.scaffoldBackgroundColor,
      child: _isLoading && _searchResponse == null
          ? _buildLoading(theme)
          : _buildResults(theme),
    );
  }

  Widget _buildLoading(ThemeData theme) {
    final primary = theme.colorScheme.primary;
    final slow = _elapsedSeconds >= 5;
    final label = slow
        ? 'Still searching the web… ${_elapsedSeconds}s'
        : 'Searching the web…';
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
      children: [
        Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: primary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                child: Text(
                  label,
                  key: ValueKey(label),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        // Honest structural placeholder for results while the real request is
        // in flight. Removed the instant results/error arrive (bounded 7s).
        for (var i = 0; i < 4; i++) ...[
          _loadingCard(theme, i == 0),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  Widget _loadingCard(ThemeData theme, bool featured) {
    final base = theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.10);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: base,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(height: 12, width: featured ? 220 : 180, color: base),
                    const SizedBox(height: 8),
                    Container(height: 10, width: 90, color: base),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(height: 10, width: double.infinity, color: base),
          const SizedBox(height: 6),
          Container(height: 10, width: featured ? 240 : 190, color: base),
        ],
      ),
    );
  }

  Widget _buildResults(ThemeData theme) {
    final response = _searchResponse;
    final results = response?.results ?? <SearchResult>[];
    final images = response?.imageResults ?? <SearchResult>[];
    final items = <Widget>[];

    if (_searchError != null) {
      items.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.redAccent.withValues(alpha: 0.35)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline, size: 18, color: Colors.redAccent.shade100),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Search could not be completed',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _searchError!,
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _performSearch,
                      icon: const Icon(Icons.refresh, size: 15),
                      label: const Text('Retry search'),
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 30),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ));
    }

    // AI Overview first: live answer, honest in-flight state, or unavailable.
    items.add(Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: _isAiLoading && (response?.aiAnswer.isEmpty ?? true)
          ? _buildAiLoading(theme)
          : (response?.aiAnswer.isNotEmpty ?? false)
              ? _buildAiAnswer(theme)
              : _buildAiEmpty(theme),
    ));
    if (images.isNotEmpty) {
      items.add(_buildImageStrip(theme, images, 'Photos', Icons.image_outlined));
    }
    final videos = response?.videoResults ?? const <SearchResult>[];
    if (videos.isNotEmpty) {
      items.add(_buildImageStrip(theme, videos, 'Videos', Icons.play_circle_outline));
    }
    final books = response?.bookResults ?? const <SearchResult>[];
    if (books.isNotEmpty) {
      items.add(_buildImageStrip(theme, books, 'Books', Icons.menu_book_outlined));
    }
    final news = response?.newsResults ?? const <SearchResult>[];
    if (news.isNotEmpty) {
      items.add(_buildImageStrip(theme, news, 'News', Icons.article_outlined));
    }
    if (response != null && response.suggestions.isNotEmpty) {
      items.add(_buildSuggestions(theme));
    }
    if (results.isEmpty) {
      if (!_isLoading) items.add(_buildEmptyState(theme));
    } else {
      for (final r in results) {
        items.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          child: _buildResultCard(theme, r),
        ));
      }
      items.add(_buildFooter(theme));
    }

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: _buildHeader(theme)),
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) => items[index],
            childCount: items.length,
          ),
        ),
      ],
    );
  }

  Widget _buildHeader(ThemeData theme) {
    final response = _searchResponse;
    final primary = theme.colorScheme.primary;
    final count = response?.resultCount ?? response?.results.length ?? 0;
    final time = response?.searchTime ?? '';

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            primary.withValues(alpha: 0.16),
            primary.withValues(alpha: 0.04),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border(
          bottom: BorderSide(color: primary.withValues(alpha: 0.15)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [primary, primary.withValues(alpha: 0.7)],
                  ),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.auto_awesome,
                        size: 13, color: Colors.white),
                    SizedBox(width: 5),
                    Text('Navigwiz Agentic Search',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Colors.white)),
                  ],
                ),
              ),
              const Spacer(),
              if (count > 0)
                Text('$count results',
                    style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.onSurfaceVariant)),
              if (count > 0 && time.isNotEmpty)
                Text(' • $time',
                    style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.onSurfaceVariant)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.search, size: 22, color: primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.query,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    height: 1.25,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAiAnswer(ThemeData theme) {
    final answer = _searchResponse?.aiAnswer ?? '';
    final primary = theme.colorScheme.primary;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            primary.withValues(alpha: 0.12),
            theme.colorScheme.primaryContainer.withValues(alpha: 0.18),
          ],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: primary.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: primary,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.auto_awesome,
                    size: 14, color: Colors.white),
              ),
              const SizedBox(width: 8),
              Text('AI Overview',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onSurface)),
            ],
          ),
          const SizedBox(height: 10),
          MarkdownBody(text: answer, onOpenUrl: _openUrl),
        ],
      ),
    );
  }

  Widget _buildAiLoading(ThemeData theme) {
    final primary = theme.colorScheme.primary;
    final slow = _elapsedSeconds >= 8;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: primary.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: primary),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  slow
                      ? 'Still summarising the top results… ${_elapsedSeconds}s'
                      : 'Summarising the top results…',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            slow
                ? 'The links below are already ready to read.'
                : 'Reading the pages already found for you.',
            style: TextStyle(
              fontSize: 11.5,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          _shimmerLine(theme, double.infinity),
          const SizedBox(height: 8),
          _shimmerLine(theme, double.infinity),
          const SizedBox(height: 8),
          _shimmerLine(theme, 180),
        ],
      ),
    );
  }

  Widget _shimmerLine(ThemeData theme, double width) {
    return _ShimmerLine(width: width);
  }

  Widget _buildAiEmpty(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: theme.dividerColor.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(Icons.auto_awesome,
              size: 16, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'AI Overview is unavailable right now — results below are still fresh.',
              style: TextStyle(
                  fontSize: 12,
                  color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildImageStrip(ThemeData theme, List<SearchResult> images,
      [String title = 'Photos', IconData icon = Icons.image_outlined]) {
    final withThumbs =
        images.where((r) => (r.imageUrl ?? '').isNotEmpty).take(10).toList();
    final fallback = withThumbs.isEmpty
        ? images.take(10).toList()
        : withThumbs;
    if (fallback.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
            children: [
              Icon(icon,
                  size: 15, color: theme.colorScheme.primary),
              const SizedBox(width: 6),
              Text(title,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onSurface)),
            ],
          ),
        ),
        SizedBox(
          height: 120,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: fallback.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final r = fallback[i];
              final thumb = (r.imageUrl ?? '').isNotEmpty
                  ? r.imageUrl!
                  : r.url;
              return GestureDetector(
                onTap: () => _openUrl(r.url),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 150,
                    color: theme.colorScheme.surfaceContainerHighest,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.network(
                          thumb,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Center(
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(r.title,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: theme
                                          .colorScheme.onSurfaceVariant)),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 4),
                            color: Colors.black.withValues(alpha: 0.55),
                            child: Text(r.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 10, color: Colors.white)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSuggestions(ThemeData theme) {
    final suggestions = _searchResponse?.suggestions ?? const <String>[];
    if (suggestions.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Related searches',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: suggestions
                .map((s) => ActionChip(
                      avatar: Icon(Icons.search,
                          size: 14, color: theme.colorScheme.primary),
                      label: Text(s,
                          style: TextStyle(
                              fontSize: 12,
                              color: theme.colorScheme.onSurface)),
                      onPressed: () => _openUrl(s),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20)),
                      side: BorderSide(
                          color: theme.colorScheme.primary.withValues(alpha: 0.3)),
                    ))
                .toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildResultCard(ThemeData theme, SearchResult result) {
    final primary = theme.colorScheme.primary;
    final domain = _domainOf(result.url);
    final letter = domain.isNotEmpty ? domain[0].toUpperCase() : '?';
    final faviconUrl = domain.isNotEmpty
        ? 'https://www.google.com/s2/favicons?domain=${Uri.encodeComponent(domain)}&sz=64'
        : null;

    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      elevation: 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _openUrl(result.url),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
                color: theme.dividerColor.withValues(alpha: 0.35)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      primary.withValues(alpha: 0.18),
                      primary.withValues(alpha: 0.05),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: faviconUrl == null
                    ? Text(letter,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: primary))
                    : Image.network(
                        faviconUrl,
                        width: 22,
                        height: 22,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => Text(letter,
                            style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: primary)),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(result.title,
                              style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: theme.colorScheme.onSurface)),
                        ),
                        Icon(Icons.north_east,
                            size: 14, color: primary.withValues(alpha: 0.8)),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(domain,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11.5, color: primary)),
                    if (result.description.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(result.description,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 12,
                              height: 1.35,
                              color: theme.colorScheme.onSurfaceVariant)),
                    ],
                    if (result.publishedDate != null &&
                        result.publishedDate!.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(_prettyDate(result.publishedDate!),
                          style: TextStyle(
                              fontSize: 10.5,
                              color: theme.colorScheme.onSurfaceVariant)),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFooter(ThemeData theme) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      padding: const EdgeInsets.symmetric(vertical: 14),
      alignment: Alignment.center,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.auto_awesome,
              size: 12, color: theme.colorScheme.primary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Curated by the Navigwiz agentic AI — every result links to a real source.',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 11,
                  color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(top: 40, bottom: 32),
      child: Center(
        child: Column(
          children: [
            Icon(Icons.search_off,
                size: 44, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 10),
            Text('No results found for "${widget.query}"',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 13,
                    color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 6),
            Text('Try different keywords or a more specific query.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 12,
                    color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _performSearch,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Search again'),
            ),
          ],
        ),
      ),
    );
  }

  String _domainOf(String url) {
    try {
      final host = Uri.parse(url).host;
      return host.replaceFirst('www.', '');
    } catch (_) {
      return url;
    }
  }

  String _prettyDate(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inDays < 1) return 'Today';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    if (diff.inDays < 30) return '${(diff.inDays / 7).floor()}w ago';
    if (diff.inDays < 365) return '${(diff.inDays / 30).floor()}mo ago';
    return dt.year.toString();
  }
}

/// Animated shimmer placeholder line: a soft highlight sweeps across so the
/// AI Overview skeleton visibly "breathes" instead of sitting as dead grey
/// bars while the brain works.
class _ShimmerLine extends StatefulWidget {
  final double width;
  const _ShimmerLine({required this.width});

  @override
  State<_ShimmerLine> createState() => _ShimmerLineState();
}

class _ShimmerLineState extends State<_ShimmerLine>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final base = cs.surfaceContainerHighest;
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        return Container(
          width: widget.width,
          height: 12,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                base,
                cs.primary.withValues(alpha: 0.22),
                base,
              ],
              stops: [
                (_ctrl.value - 0.35).clamp(0.0, 1.0),
                _ctrl.value.clamp(0.0, 1.0),
                (_ctrl.value + 0.35).clamp(0.0, 1.0),
              ],
            ),
          ),
        );
      },
    );
  }
}
