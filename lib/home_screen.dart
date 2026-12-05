import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'cat_api.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.api});

  final CatApi? api;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final CatApi _api = widget.api ?? CatApi();

  int _tab = 0;
  int _likes = 0;
  Cat? _cat;
  Uri? _previousPhoto;
  Uint8List? _photo;
  bool _loadingCat = false;
  String? _catError;
  List<Breed>? _breeds;
  bool _loadingBreeds = false;
  String? _breedsError;

  @override
  void initState() {
    super.initState();
    _loadCat();
  }

  @override
  void dispose() {
    if (widget.api == null) _api.close();
    super.dispose();
  }

  Future<void> _loadCat({bool? liked}) async {
    if (_loadingCat || (liked != null && _photo == null)) return;

    setState(() {
      _loadingCat = true;
      _catError = null;
      if (liked == true) _likes++;
      if (liked != null) {
        _previousPhoto = _cat?.photoUrl;
        _cat = null;
        _photo = null;
      }
    });

    Cat? candidate = _cat;
    try {
      candidate ??= await _api.nextCat(previousPhoto: _previousPhoto);
      if (!mounted) return;
      final photo = await _api.photo(candidate.photoUrl);
      if (!mounted) return;
      setState(() {
        _cat = candidate;
        _photo = photo;
      });
    } on CatApiError catch (error) {
      if (!mounted) return;
      setState(() {
        _cat = candidate;
        _catError = error.message;
      });
    } finally {
      if (mounted) setState(() => _loadingCat = false);
    }
  }

  Future<void> _loadBreeds() async {
    if (_loadingBreeds || _breeds != null) return;
    setState(() {
      _loadingBreeds = true;
      _breedsError = null;
    });
    try {
      final breeds = await _api.breeds();
      if (!mounted) return;
      setState(() => _breeds = breeds);
    } on CatApiError catch (error) {
      if (!mounted) return;
      setState(() => _breedsError = error.message);
    } finally {
      if (mounted) setState(() => _loadingBreeds = false);
    }
  }

  void _selectTab(int tab) {
    setState(() => _tab = tab);
    if (tab == 1 && _breedsError == null) _loadBreeds();
  }

  void _openBreed(Breed breed, {Uint8List? photo}) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => _BreedDetails(breed: breed, photo: photo),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Кототиндер',
          style: TextStyle(fontFamily: 'serif', fontWeight: FontWeight.w700),
        ),
        actions: [
          if (_tab == 0)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 16),
              child: Semantics(
                key: const ValueKey('like_counter'),
                identifier: 'like_counter',
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    color: colors.secondaryContainer,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.favorite_rounded,
                          size: 17,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 6),
                        Text('$_likes'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: IndexedStack(
          index: _tab,
          children: [_buildFeed(context), _buildCatalog(context)],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: _selectTab,
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.pets_outlined),
            selectedIcon: Icon(Icons.pets_rounded),
            label: 'Коты',
          ),
          Semantics(
            key: const ValueKey('breeds_tab'),
            identifier: 'breeds_tab',
            child: const NavigationDestination(
              icon: Icon(Icons.menu_book_outlined),
              selectedIcon: Icon(Icons.menu_book_rounded),
              label: 'Породы',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFeed(BuildContext context) {
    final cat = _cat;
    final photo = _photo;
    final error = _catError;

    if (_loadingCat) return const _Loading('Ищем кота…');
    if (error != null) {
      return _LoadError(message: error, retry: _loadCat);
    }
    if (cat == null || photo == null) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final photoHeight = (constraints.maxHeight - 166).clamp(195.0, 510.0);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _CatCard(
                    key: ObjectKey(cat),
                    label: cat.breed.name,
                    photo: photo,
                    height: photoHeight,
                    open: () => _openBreed(cat.breed, photo: photo),
                    decide: (liked) => _loadCat(liked: liked),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      Semantics(
                        key: const ValueKey('dislike_button'),
                        identifier: 'dislike_button',
                        child: OutlinedButton.icon(
                          onPressed: () => _loadCat(liked: false),
                          icon: const Icon(Icons.close_rounded),
                          label: const Text('Пропустить'),
                        ),
                      ),
                      Semantics(
                        key: const ValueKey('like_button'),
                        identifier: 'like_button',
                        child: FilledButton.icon(
                          onPressed: () => _loadCat(liked: true),
                          icon: const Icon(Icons.favorite_rounded),
                          label: const Text('Лайк'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Свайп влево — пропуск, вправо — лайк',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCatalog(BuildContext context) {
    final breeds = _breeds;
    final error = _breedsError;
    if (_loadingBreeds) return const _Loading('Загружаем породы…');
    if (error != null) {
      return _LoadError(message: error, retry: _loadBreeds);
    }
    if (breeds == null) return const SizedBox.shrink();

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView.separated(
          key: const PageStorageKey('breed_list'),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          itemCount: breeds.length,
          separatorBuilder: (context, index) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final breed = breeds[index];
            final origin = breed.traits['Происхождение'];
            return ListTile(
              onTap: () => _openBreed(breed),
              title: Text(breed.name),
              subtitle: origin == null ? null : Text(origin),
              trailing: const Icon(Icons.chevron_right_rounded),
            );
          },
        ),
      ),
    );
  }
}

class _CatCard extends StatefulWidget {
  const _CatCard({
    super.key,
    required this.label,
    required this.photo,
    required this.height,
    required this.open,
    required this.decide,
  });

  final String label;
  final Uint8List photo;
  final double height;
  final VoidCallback open;
  final ValueChanged<bool> decide;

  @override
  State<_CatCard> createState() => _CatCardState();
}

class _CatCardState extends State<_CatCard> {
  double _drag = 0;

  void _finishDrag() {
    final distance = _drag;
    setState(() => _drag = 0);
    if (distance.abs() >= 55) widget.decide(distance > 0);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      key: const ValueKey('cat_card'),
      identifier: 'cat_card',
      child: GestureDetector(
        onTap: widget.open,
        onHorizontalDragUpdate: (event) =>
            setState(() => _drag += event.delta.dx),
        onHorizontalDragEnd: (event) => _finishDrag(),
        onHorizontalDragCancel: () => setState(() => _drag = 0),
        child: Transform.translate(
          offset: Offset((_drag * 0.6).clamp(-72, 72).toDouble(), 0),
          child: Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            color: colors.secondaryContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(26),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: widget.height,
                  child: Stack(
                    alignment: Alignment.center,
                    fit: StackFit.expand,
                    children: [
                      Image.memory(widget.photo, fit: BoxFit.cover),
                      if (_drag.abs() > 20)
                        Center(
                          child: CircleAvatar(
                            radius: 25,
                            backgroundColor: colors.surface,
                            foregroundColor: colors.primary,
                            child: Icon(
                              _drag > 0
                                  ? Icons.favorite_rounded
                                  : Icons.close_rounded,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 14, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          key: const ValueKey('cat_breed_name'),
                          identifier: 'cat_breed_name',
                          child: Text(
                            widget.label,
                            style: const TextStyle(
                              fontFamily: 'serif',
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const Icon(Icons.arrow_outward_rounded, size: 20),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BreedDetails extends StatelessWidget {
  const _BreedDetails({required this.breed, this.photo});

  final Breed breed;
  final Uint8List? photo;

  @override
  Widget build(BuildContext context) {
    final image = photo;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(image == null ? 'Порода' : 'О коте')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                if (image != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: AspectRatio(
                      aspectRatio: 1.35,
                      child: ColoredBox(
                        color: colors.secondaryContainer,
                        child: Image.memory(image, fit: BoxFit.contain),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
                Text(
                  breed.name,
                  style: const TextStyle(
                    fontFamily: 'serif',
                    fontWeight: FontWeight.w700,
                    fontSize: 32,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  breed.description,
                  style: const TextStyle(fontSize: 16, height: 1.5),
                ),
                if (breed.traits.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Card(
                    margin: EdgeInsets.zero,
                    color: colors.secondaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 12,
                        children: [
                          for (final trait in breed.traits.entries)
                            Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: '${trait.key}\n',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  TextSpan(text: trait.value),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 14,
        children: [const CircularProgressIndicator(), Text(label)],
      ),
    );
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.retry});

  final String message;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(22),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 14,
            children: [
              CircleAvatar(
                radius: 29,
                backgroundColor: colors.secondaryContainer,
                foregroundColor: colors.primary,
                child: const Icon(Icons.cloud_off_outlined, size: 28),
              ),
              Text(message, textAlign: TextAlign.center),
              Semantics(
                key: const ValueKey('retry_button'),
                identifier: 'retry_button',
                child: FilledButton.icon(
                  onPressed: retry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Повторить'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
