import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;

// ============================================================
// GEOSERVER CONFIGURATION
// ============================================================

const String geoserverWmsUrl =
    'http://14.139.43.115:8086/geoserver/samvedan/wms';

const String geoserverWfsUrl =
    'http://14.139.43.115:8086/geoserver/samvedan/ows';

const String geoserverLayerName = 'samvedan:horti_zaid';

const String wmsVersion = '1.1.1';
const String wfsVersion = '2.0.0';

// Exact GeoServer field names.
const String districtField = 'dtname';
const String blockField = 'block';
const String cropField = 'veg_name';
const String geometryField = 'geom'; // Change if your layer uses another name.
const String areaField = 'area';
const int wfsSuggestionLimit = 100;

const Color ink = Color(0xFF142A3B);
const Color navy = Color(0xFF102B3F);
const Color teal = Color(0xFF087E8B);
const Color canvas = Color(0xFFF3F6F8);

void main() => runApp(const GisExplorerApp());

// ============================================================
// CQL FILTER HELPERS
// ============================================================

String escapeCql(String value) {
  return value.replaceAll("'", "''");
}

String buildCqlFilter({
  String? district,
  String? block,
  List<String> crops = const [],
}) {
  final filters = <String>[];

  if (district != null && district.trim().isNotEmpty) {
    filters.add("$districtField='${escapeCql(district.trim())}'");
  }

  if (block != null && block.trim().isNotEmpty) {
    filters.add("$blockField='${escapeCql(block.trim())}'");
  }

  if (crops.isNotEmpty) {
    final values = crops.map((crop) => "'${escapeCql(crop)}'").join(',');

    filters.add('$cropField IN ($values)');
  }

  return filters.isEmpty ? 'INCLUDE' : filters.join(' AND ');
}

// ============================================================
// GEOSERVER WFS SERVICE
// ============================================================

class GeoServerWfsService {
  GeoServerWfsService({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  Future<Map<String, dynamic>?> identifyFeature({
    required double latitude,
    required double longitude,
    String? cqlFilter,
  }) async {
    final pointFilter =
        'INTERSECTS($geometryField,POINT($longitude $latitude))';

    final filters = <String>[];

    if (cqlFilter != null && cqlFilter != 'INCLUDE') {
      filters.add('($cqlFilter)');
    }

    filters.add(pointFilter);

    final uri = Uri.parse(geoserverWfsUrl).replace(
      queryParameters: {
        'service': 'WFS',
        'version': wfsVersion,
        'request': 'GetFeature',
        'typeNames': geoserverLayerName,
        'outputFormat': 'application/json',
        'propertyName': '$cropField,$areaField,$districtField,$blockField',
        'count': '1',
        'CQL_FILTER': filters.join(' AND '),
      },
    );

    final response = await _client
        .get(uri)
        .timeout(const Duration(seconds: 30));

    if (response.statusCode != 200) {
      throw Exception('GeoServer identify error: ${response.statusCode}');
    }

    final decoded = jsonDecode(response.body);

    if (decoded is! Map<String, dynamic>) {
      throw Exception('Invalid GeoServer identify response.');
    }

    final features = decoded['features'] as List? ?? [];

    if (features.isEmpty) return null;

    final feature = features.first;

    if (feature is! Map<String, dynamic>) return null;

    final properties = feature['properties'] as Map<String, dynamic>?;

    return properties;
  }

  Future<List<String>> getSuggestions({
    required String property,
    String? district,
    String? block,
    String? searchText,
  }) async {
    final filters = <String>[];

    if (district != null && district.isNotEmpty) {
      filters.add("$districtField='${escapeCql(district)}'");
    }

    if (block != null && block.isNotEmpty) {
      filters.add("$blockField='${escapeCql(block)}'");
    }

    final search = searchText?.trim() ?? '';

    if (search.isNotEmpty) {
      // Search the exact GeoServer property being displayed.
      filters.add("$property ILIKE '%${escapeCql(search)}%'");
    }

    final cqlFilter = filters.isEmpty ? 'INCLUDE' : filters.join(' AND ');

    final uri = Uri.parse(geoserverWfsUrl).replace(
      queryParameters: {
        'service': 'WFS',
        'version': wfsVersion,
        'request': 'GetFeature',
        'typeNames': geoserverLayerName,
        'propertyName': property,
        'outputFormat': 'application/json',
        'count': '$wfsSuggestionLimit',
        'CQL_FILTER': cqlFilter,
      },
    );

    final response = await _client
        .get(uri)
        .timeout(const Duration(seconds: 45));

    if (response.statusCode != 200) {
      throw Exception(
        'GeoServer WFS error (${response.statusCode}): '
        '${response.body}',
      );
    }

    final decoded = jsonDecode(response.body);

    if (decoded is! Map<String, dynamic>) {
      throw Exception('Invalid GeoServer response.');
    }

    final features = decoded['features'] as List? ?? [];

    final values = <String>{};

    for (final feature in features) {
      if (feature is! Map<String, dynamic>) continue;

      final properties = feature['properties'] as Map<String, dynamic>?;

      if (properties == null) continue;

      final value = properties[property]?.toString().trim() ?? '';

      if (value.isNotEmpty && value.toLowerCase() != 'null') {
        values.add(value);
      }
    }

    final result = values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    return result;
  }

  Future<int> getFeatureCount({String? cqlFilter}) async {
    final params = <String, String>{
      'service': 'WFS',
      'version': wfsVersion,
      'request': 'GetFeature',
      'typeNames': geoserverLayerName,
      'resultType': 'hits',
      if (cqlFilter != null && cqlFilter != 'INCLUDE') 'CQL_FILTER': cqlFilter,
    };

    final uri = Uri.parse(geoserverWfsUrl).replace(queryParameters: params);

    final response = await _client
        .get(uri)
        .timeout(const Duration(seconds: 45));

    if (response.statusCode != 200) {
      throw Exception('GeoServer count error: ${response.statusCode}');
    }

    final match = RegExp(
      r'(?:numberMatched|numberOfFeatures)\s*=\s*["\x27](\d+)["\x27]',
    ).firstMatch(response.body);

    if (match == null) {
      throw Exception('Could not read polygon count: ${response.body}');
    }

    return int.parse(match.group(1)!);
  }

  void dispose() => _client.close();
}

// ============================================================
// WMS TILE PROVIDER
// ============================================================

class GeoServerWmsTileProvider implements TileProvider {
  GeoServerWmsTileProvider({
    required this.wmsUrl,
    required this.layerName,
    required this.cqlFilter,
  });

  final String wmsUrl;
  final String layerName;
  final String cqlFilter;

  static const int tileSize = 256;
  static const double originShift = 20037508.342789244;

  @override
  Future<Tile> getTile(int x, int y, int? zoom) async {
    if (zoom == null || zoom < 0) {
      return TileProvider.noTile;
    }

    try {
      final double totalTiles = math.pow(2, zoom).toDouble();

      final double resolution = (2 * originShift) / (totalTiles * tileSize);

      final double minX = -originShift + (x * tileSize * resolution);

      final double maxX = minX + (tileSize * resolution);

      final double maxY = originShift - (y * tileSize * resolution);

      final double minY = maxY - (tileSize * resolution);

      final bbox =
          '${minX.toStringAsFixed(3)},'
          '${minY.toStringAsFixed(3)},'
          '${maxX.toStringAsFixed(3)},'
          '${maxY.toStringAsFixed(3)}';

      final uri = Uri.parse(wmsUrl).replace(
        queryParameters: {
          'service': 'WMS',
          'version': wmsVersion,
          'request': 'GetMap',
          'layers': layerName,
          'styles': '',
          'srs': 'EPSG:3857',
          'bbox': bbox,
          'width': '$tileSize',
          'height': '$tileSize',
          'format': 'image/png',
          'transparent': 'true',
          'CQL_FILTER': cqlFilter,
        },
      );

      final response = await http.get(uri).timeout(const Duration(seconds: 25));

      if (response.statusCode == 200 &&
          response.bodyBytes.isNotEmpty &&
          response.headers['content-type']?.contains('image') == true) {
        return Tile(tileSize, tileSize, response.bodyBytes);
      }

      debugPrint(
        'WMS tile error: ${response.statusCode} '
        '${response.headers['content-type']}',
      );

      return TileProvider.noTile;
    } catch (e) {
      debugPrint('WMS tile request failed: $e');
      return TileProvider.noTile;
    }
  }
}

// ============================================================
// APPLICATION
// ============================================================

class GisExplorerApp extends StatelessWidget {
  const GisExplorerApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: teal,
      brightness: Brightness.light,
    );

    return MaterialApp(
      title: 'GIS Explorer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: canvas,
        fontFamily: 'Roboto',
        appBarTheme: const AppBarTheme(
          backgroundColor: navy,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFFF8FAFB),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 15,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFE1E8ED)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFE1E8ED)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: teal, width: 1.5),
          ),
        ),
      ),
      home: const GisExplorerPage(),
    );
  }
}

// ============================================================
// GIS EXPLORER PAGE
// ============================================================

class GisExplorerPage extends StatefulWidget {
  const GisExplorerPage({super.key});

  @override
  State<GisExplorerPage> createState() => _GisExplorerPageState();
}

class _GisExplorerPageState extends State<GisExplorerPage> {
  final GeoServerWfsService _wfs = GeoServerWfsService();

  static const LatLng _initialCenter = LatLng(26.8467, 80.9462);

  GoogleMapController? _mapController;

  Map<String, dynamic>? _selectedFeature;

  bool _isIdentifyingFeature = false;

  Offset? _infoCardPosition;

  int _identifyRequestId = 0;

  // Filter selections use the exact GeoServer field names.
  String? _selectedDistrict;
  String? _selectedBlock;

  int _totalPolygonCount = 0;
  bool _isLoadingPolygonCount = false;

  // Empty crop selection means All Crops.
  final Set<String> _selectedCrops = {};

  // WFS suggestions.
  List<String> _districtSuggestions = [];
  List<String> _blockSuggestions = [];
  List<String> _cropSuggestions = [];

  // Search controllers.
  final TextEditingController _districtController = TextEditingController();

  final TextEditingController _blockController = TextEditingController();

  final TextEditingController _cropController = TextEditingController();

  Timer? _districtDebounce;
  Timer? _blockDebounce;
  Timer? _cropDebounce;

  bool _loadingDistricts = false;
  bool _loadingBlocks = false;
  bool _loadingCrops = false;

  bool _filtersExpanded = true;
  bool _satellite = false;
  bool _mapExpanded = false;

  bool _showWmsLayer = true;
  double _wmsTransparency = 0.15;

  String? _error;

  int _overlayRevision = 0;

  late TileOverlay _wmsOverlay;

  @override
  void initState() {
    super.initState();

    _refreshWmsOverlay();

    _loadDistrictSuggestions();
  }

  Future<void> _identifyPolygon(LatLng position) async {
    debugPrint('MAP TAPPED: ${position.latitude}, ${position.longitude}');
    final requestId = ++_identifyRequestId;

    if (!mounted || _mapController == null) return;

    try {
      // Get the tapped position before making the network request.
      final screenCoordinate = await _mapController!.getScreenCoordinate(
        position,
      );

      if (!mounted || requestId != _identifyRequestId) return;

      final pixelRatio = MediaQuery.of(context).devicePixelRatio;

      setState(() {
        _selectedFeature = null;
        _isIdentifyingFeature = true;

        _infoCardPosition = Offset(
          screenCoordinate.x / pixelRatio,
          screenCoordinate.y / pixelRatio,
        );
      });

      final properties = await _wfs.identifyFeature(
        latitude: position.latitude,
        longitude: position.longitude,
        cqlFilter: _currentCqlFilter,
      );

      debugPrint('IDENTIFY RESULT: $properties');

      if (!mounted || requestId != _identifyRequestId) return;

      setState(() {
        _isIdentifyingFeature = false;

        _selectedFeature =
            properties ?? {'_error': 'No polygon found at this location.'};
      });
    } catch (e) {
      if (!mounted || requestId != _identifyRequestId) return;

      setState(() {
        _isIdentifyingFeature = false;
        _selectedFeature = {'_error': 'Could not retrieve crop information.'};
      });

      debugPrint('Polygon identify error: $e');
    }
  }

  Widget _buildFeatureInfoCard() {
    final properties = _selectedFeature ?? {};

    final isError = properties.containsKey('_error');

    final cropName = properties[cropField]?.toString() ?? 'Not available';

    final rawArea = properties[areaField];

    final area = rawArea == null ? 'Not available' : '$rawArea';
    final district = properties[districtField]?.toString() ?? '';
    final block = properties[blockField]?.toString() ?? '';

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          width: 235,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withValues(alpha: 0.94),
                const Color(0xFFEAF7F5).withValues(alpha: 0.88),
              ],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.85),
              width: 1.3,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF102B3F).withValues(alpha: 0.20),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: teal.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.eco_rounded, color: teal, size: 19),
                  ),
                  const SizedBox(width: 9),
                  const Expanded(
                    child: Text(
                      'Crop information',
                      style: TextStyle(
                        color: ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: _closeFeatureInfo,
                    borderRadius: BorderRadius.circular(20),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(
                        Icons.close_rounded,
                        color: Color(0xFF71818D),
                        size: 19,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 11),
              if (_isIdentifyingFeature)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: CircularProgressIndicator(
                      color: teal,
                      strokeWidth: 2.5,
                    ),
                  ),
                )
              else if (isError)
                Text(
                  properties['_error'].toString(),
                  style: const TextStyle(
                    color: Color(0xFFB7473D),
                    fontSize: 11,
                  ),
                )
              else ...[
                _featureInfoRow(Icons.grass_rounded, 'Vegetable', cropName),
                const SizedBox(height: 9),
                _featureInfoRow(Icons.square_foot_rounded, 'Crop area', area),
                if (district.isNotEmpty || block.isNotEmpty) ...[
                  const SizedBox(height: 9),
                  const Divider(height: 1, color: Color(0xFFDCE8E8)),
                  const SizedBox(height: 8),
                  Text(
                    [
                      if (district.isNotEmpty) district,
                      if (block.isNotEmpty) block,
                    ].join(' • '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF71818D),
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _featureInfoRow(IconData icon, String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: teal, size: 17),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  color: Color(0xFF71818D),
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: const TextStyle(
                  color: ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _closeFeatureInfo() {
    ++_identifyRequestId;

    setState(() {
      _selectedFeature = null;
      _isIdentifyingFeature = false;
      _infoCardPosition = null;
    });
  }

  Future<void> _loadPolygonCount() async {
    if (!mounted) return;

    setState(() {
      _isLoadingPolygonCount = true;
    });

    try {
      final count = await _wfs.getFeatureCount(cqlFilter: _currentCqlFilter);

      if (!mounted) return;

      setState(() {
        _totalPolygonCount = count;
        _isLoadingPolygonCount = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _isLoadingPolygonCount = false;
      });

      debugPrint('Polygon count error: $e');
    }
  }

  @override
  void dispose() {
    _districtDebounce?.cancel();
    _blockDebounce?.cancel();
    _cropDebounce?.cancel();

    _districtController.dispose();
    _blockController.dispose();
    _cropController.dispose();

    _wfs.dispose();

    super.dispose();
  }

  // ==========================================================
  // CURRENT FILTER STATUS
  // ==========================================================

  String get _currentCqlFilter {
    return buildCqlFilter(
      district: _selectedDistrict,
      block: _selectedBlock,
      crops: _selectedCrops.toList(),
    );
  }

  String get _selectedName {
    final values = <String>[];

    if (_selectedDistrict != null) {
      values.add(_selectedDistrict!);
    }

    if (_selectedBlock != null) {
      values.add(_selectedBlock!);
    }

    if (_selectedCrops.isNotEmpty) {
      values.addAll(_selectedCrops);
    } else if (_selectedBlock != null) {
      values.add('All crops');
    }

    return values.isEmpty ? 'Select a district to begin' : values.join('  ›  ');
  }

  String get _selectedLevel {
    if (_selectedCrops.isNotEmpty) return 'Crop';
    if (_selectedBlock != null) return 'Block';
    if (_selectedDistrict != null) return 'District';
    return 'No filter selected';
  }

  Set<TileOverlay> get _tileOverlays => _showWmsLayer ? {_wmsOverlay} : {};

  // ==========================================================
  // WFS SUGGESTIONS
  // ==========================================================

  Future<void> _loadDistrictSuggestions({String? searchText}) async {
    if (!mounted) return;

    setState(() {
      _loadingDistricts = true;
      _error = null;
    });

    try {
      final values = await _wfs.getSuggestions(
        property: districtField,
        searchText: searchText,
      );

      if (!mounted) return;

      setState(() {
        _districtSuggestions = values;
        _loadingDistricts = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _loadingDistricts = false;
        _error = 'Could not retrieve district suggestions.\n$e';
      });
    }
  }

  Future<void> _loadBlockSuggestions({String? searchText}) async {
    final district = _selectedDistrict;
    if (district == null || !mounted) return;

    setState(() {
      _loadingBlocks = true;
      _error = null;
    });

    try {
      final values = await _wfs.getSuggestions(
        property: blockField,
        district: district,
        searchText: searchText,
      );

      if (!mounted || district != _selectedDistrict) return;

      setState(() {
        _blockSuggestions = values;
        _loadingBlocks = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _loadingBlocks = false;
        _error = 'Could not retrieve block suggestions.\n$e';
      });
    }
  }

  Future<void> _loadCropSuggestions({String? searchText}) async {
    final district = _selectedDistrict;
    final block = _selectedBlock;

    if (district == null || block == null || !mounted) return;

    setState(() {
      _loadingCrops = true;
      _error = null;
    });

    try {
      final values = await _wfs.getSuggestions(
        property: cropField,
        district: district,
        block: block,
        searchText: searchText,
      );

      if (!mounted ||
          district != _selectedDistrict ||
          block != _selectedBlock) {
        return;
      }

      setState(() {
        _cropSuggestions = values;
        _loadingCrops = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _loadingCrops = false;
        _error = 'Could not retrieve crop suggestions.\n$e';
      });
    }
  }

  // ==========================================================
  // SEARCH DEBOUNCING
  // ==========================================================

  void _onDistrictSearch(String value) {
    _districtDebounce?.cancel();

    _districtDebounce = Timer(
      const Duration(milliseconds: 500),
      () => _loadDistrictSuggestions(searchText: value),
    );
  }

  void _onBlockSearch(String value) {
    _blockDebounce?.cancel();

    _blockDebounce = Timer(
      const Duration(milliseconds: 500),
      () => _loadBlockSuggestions(searchText: value),
    );
  }

  void _onCropSearch(String value) {
    _cropDebounce?.cancel();

    _cropDebounce = Timer(
      const Duration(milliseconds: 500),
      () => _loadCropSuggestions(searchText: value),
    );
  }

  // ==========================================================
  // FILTER SELECTION
  // ==========================================================

  Future<void> _selectDistrict(String value) async {
    setState(() {
      _selectedDistrict = value;
      _selectedBlock = null;
      _selectedCrops.clear();

      _blockSuggestions = [];
      _cropSuggestions = [];

      _blockController.clear();
      _cropController.clear();

      _error = null;
    });

    _refreshWmsOverlay();
    _loadPolygonCount();
    await _loadBlockSuggestions();
  }

  Future<void> _selectBlock(String value) async {
    setState(() {
      _selectedBlock = value;
      _selectedCrops.clear();

      _cropSuggestions = [];
      _cropController.clear();

      _error = null;
    });

    _refreshWmsOverlay();
    _loadPolygonCount();
    await _loadCropSuggestions();
  }

  void _toggleCrop(String crop) {
    setState(() {
      if (_selectedCrops.contains(crop)) {
        _selectedCrops.remove(crop);
      } else {
        _selectedCrops.add(crop);
      }

      _error = null;
    });

    _refreshWmsOverlay();
    _loadPolygonCount();
  }

  void _selectAllCrops() {
    setState(() {
      _selectedCrops.clear();
      _error = null;
    });

    _refreshWmsOverlay();
    _loadPolygonCount();
  }

  void _clearFilters() {
    setState(() {
      _selectedDistrict = null;
      _selectedBlock = null;
      _selectedCrops.clear();

      _blockSuggestions = [];
      _cropSuggestions = [];

      _districtController.clear();
      _blockController.clear();
      _cropController.clear();

      _error = null;

      // Close the selected polygon information card.
      _selectedFeature = null;
      _infoCardPosition = null;
      _isIdentifyingFeature = false;
      _identifyRequestId++;

      _totalPolygonCount = 0;
    });

    _refreshWmsOverlay();

    _mapController?.animateCamera(
      CameraUpdate.newCameraPosition(
        const CameraPosition(target: _initialCenter, zoom: 7.5),
      ),
    );

    _loadDistrictSuggestions();
  }

  // ==========================================================
  // WMS OVERLAY
  // ==========================================================

  void _refreshWmsOverlay() {
    _overlayRevision++;

    _wmsOverlay = TileOverlay(
      tileOverlayId: TileOverlayId('geoserver_wms_$_overlayRevision'),
      tileProvider: GeoServerWmsTileProvider(
        wmsUrl: geoserverWmsUrl,
        layerName: geoserverLayerName,
        cqlFilter: _currentCqlFilter,
      ),
      transparency: _wmsTransparency,
      zIndex: 1,
    );

    if (mounted) {
      setState(() {});
    }
  }

  void _toggleWmsLayer(bool value) {
    setState(() {
      _showWmsLayer = value;
    });
  }

  void _updateWmsTransparency(double value) {
    setState(() {
      _wmsTransparency = value;

      _wmsOverlay = TileOverlay(
        tileOverlayId: TileOverlayId('geoserver_wms_${++_overlayRevision}'),
        tileProvider: GeoServerWmsTileProvider(
          wmsUrl: geoserverWmsUrl,
          layerName: geoserverLayerName,
          cqlFilter: _currentCqlFilter,
        ),
        transparency: value,
        zIndex: 1,
      );
    });
  }

  // ==========================================================
  // COMMON UI
  // ==========================================================

  Widget _sectionLabel(String text, {String? helper}) {
    return Row(
      children: [
        Text(
          text,
          style: const TextStyle(
            color: ink,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (helper != null) ...[
          const Spacer(),
          Text(
            helper,
            style: const TextStyle(color: Color(0xFF82919C), fontSize: 11),
          ),
        ],
      ],
    );
  }

  // ==========================================================
  // SEARCHABLE FIELD WITH DROPDOWN SUGGESTIONS
  // ==========================================================

  Widget _searchableField({
    required String label,
    required String hint,
    required IconData icon,
    required TextEditingController controller,
    required List<String> suggestions,
    required ValueChanged<String> onSearch,
    required ValueChanged<String> onSelected,
    required bool loading,
  }) {
    return Autocomplete<String>(
      key: ValueKey('$label-${suggestions.length}'),
      initialValue: TextEditingValue(text: controller.text),
      optionsBuilder: (TextEditingValue value) {
        final query = value.text.trim().toLowerCase();

        if (query.isEmpty) {
          return suggestions;
        }

        return suggestions.where((item) => item.toLowerCase().contains(query));
      },
      onSelected: (value) {
        controller.text = value;
        onSelected(value);
      },
      optionsViewBuilder: (context, onOptionSelected, options) {
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 5,
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220, maxWidth: 420),
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 6),
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final option = options.elementAt(index);

                  return InkWell(
                    onTap: () => onOptionSelected(option),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      child: Row(
                        children: [
                          Icon(icon, size: 17, color: teal),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              option,
                              style: const TextStyle(color: ink, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
      fieldViewBuilder: (context, textController, focusNode, onFieldSubmitted) {
        if (textController.text != controller.text) {
          textController.value = controller.value;
        }

        return TextField(
          controller: textController,
          focusNode: focusNode,
          onChanged: (value) {
            controller.value = textController.value;
            onSearch(value);
          },
          onSubmitted: (value) {
            final match = suggestions.where(
              (item) => item.toLowerCase() == value.trim().toLowerCase(),
            );

            if (match.isNotEmpty) {
              controller.text = match.first;
              onSelected(match.first);
            }
          },
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            labelStyle: const TextStyle(
              fontSize: 12,
              color: Color(0xFF687C89),
              fontWeight: FontWeight.w600,
            ),
            prefixIcon: Icon(icon, size: 19, color: teal),
            suffixIcon: loading
                ? const Padding(
                    padding: EdgeInsets.all(13),
                    child: SizedBox(
                      height: 17,
                      width: 17,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : const Icon(
                    Icons.arrow_drop_down_rounded,
                    color: Color(0xFF71818D),
                  ),
          ),
        );
      },
    );
  }

  // ==========================================================
  // HEADER
  // ==========================================================

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 16, 15),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF102A43), Color(0xFF075B65)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Row(
          children: [
            Container(
              height: 46,
              width: 46,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
              ),
              child: const Icon(
                Icons.travel_explore_rounded,
                color: Colors.white,
                size: 27,
              ),
            ),
            const SizedBox(width: 13),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'GIS EXPLORER',
                    style: TextStyle(
                      fontSize: 17,
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                  SizedBox(height: 3),
                  Text(
                    'Geospatial Intelligence Platform',
                    style: TextStyle(fontSize: 11, color: Color(0xFFD0E4E7)),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Refresh suggestions',
              onPressed: _clearFilters,
              icon: const Icon(Icons.refresh_rounded, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================================
  // FILTER CARD
  // ==========================================================

  Widget _buildFilters() {
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE8EEF1)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x10142A3B),
            blurRadius: 18,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () {
              setState(() {
                _filtersExpanded = !_filtersExpanded;
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
              child: Row(
                children: [
                  Container(
                    height: 38,
                    width: 38,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE8F4F3),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.tune_rounded, color: teal),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Explore locations',
                          style: TextStyle(
                            color: ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _selectedName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF83929C),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Reset filters',
                    onPressed: _clearFilters,
                    icon: const Icon(
                      Icons.restart_alt_rounded,
                      color: teal,
                      size: 21,
                    ),
                  ),
                  Icon(
                    _filtersExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    color: const Color(0xFF71818D),
                  ),
                ],
              ),
            ),
          ),
          if (_filtersExpanded) ...[
            const Divider(height: 1, color: Color(0xFFEDF1F3)),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'GEOSERVER LAYER FILTERS',
                    style: TextStyle(
                      fontSize: 10,
                      letterSpacing: 1,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF81919B),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // DISTRICT: dtname
                  _searchableField(
                    label: 'District',
                    hint: 'Search or select district',
                    icon: Icons.location_city_rounded,
                    controller: _districtController,
                    suggestions: _districtSuggestions,
                    loading: _loadingDistricts,
                    onSearch: _onDistrictSearch,
                    onSelected: _selectDistrict,
                  ),

                  // BLOCK: block
                  AnimatedSize(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                    child: _selectedDistrict == null
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: _searchableField(
                              label: 'Block',
                              hint: 'Search or select block',
                              icon: Icons.account_tree_outlined,
                              controller: _blockController,
                              suggestions: _blockSuggestions,
                              loading: _loadingBlocks,
                              onSearch: _onBlockSearch,
                              onSelected: _selectBlock,
                            ),
                          ),
                  ),

                  // CROP: veg_name
                  AnimatedSize(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                    child: _selectedBlock == null
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _searchableField(
                                  label: 'Crop / Vegetable',
                                  hint: 'Search crops to add',
                                  icon: Icons.eco_outlined,
                                  controller: _cropController,
                                  suggestions: _cropSuggestions,
                                  loading: _loadingCrops,
                                  onSearch: _onCropSearch,
                                  onSelected: _toggleCrop,
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        _selectedCrops.isEmpty
                                            ? 'All crops are included'
                                            : '${_selectedCrops.length} crop(s) selected',
                                        style: const TextStyle(
                                          color: Color(0xFF526572),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: _selectAllCrops,
                                      child: const Text(
                                        'All crops',
                                        style: TextStyle(
                                          color: teal,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (_selectedCrops.isNotEmpty)
                                  Wrap(
                                    spacing: 7,
                                    runSpacing: 7,
                                    children: _selectedCrops.map((crop) {
                                      return InputChip(
                                        label: Text(
                                          crop,
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                        selected: true,
                                        selectedColor: const Color(0xFFDDF1EF),
                                        checkmarkColor: teal,
                                        deleteIconColor: teal,
                                        onDeleted: () => _toggleCrop(crop),
                                        onPressed: () => _toggleCrop(crop),
                                      );
                                    }).toList(),
                                  ),
                              ],
                            ),
                          ),
                  ),

                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF2F0),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.error_outline_rounded,
                            color: Color(0xFFBD5145),
                            size: 19,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(
                                color: Color(0xFF98443B),
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 9),
                  const Text(
                    'Suggestions are based on up to 100 matching WFS records. '
                    'Type to search for additional values.',
                    style: TextStyle(color: Color(0xFF8998A1), fontSize: 10),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ==========================================================
  // MAP LEGEND
  // ==========================================================

  Widget _legendItem(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
            color: Color(0xFF526572),
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  // ==========================================================
  // MAP CARD
  // ==========================================================

  Widget _mapCard({bool expanded = false}) {
    return Container(
      margin: expanded
          ? EdgeInsets.zero
          : const EdgeInsets.fromLTRB(16, 2, 16, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(expanded ? 0 : 20),
        border: expanded ? null : Border.all(color: const Color(0xFFE5EBEF)),
        boxShadow: expanded
            ? const []
            : const [
                BoxShadow(
                  color: Color(0x0C1C3545),
                  blurRadius: 16,
                  offset: Offset(0, 5),
                ),
              ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          if (!expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(15, 12, 12, 11),
              child: Row(
                children: [
                  Container(
                    width: 31,
                    height: 31,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEAF4F4),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(
                      Icons.map_outlined,
                      color: teal,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 9),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Map view',
                          style: TextStyle(
                            color: ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Google Maps + GeoServer WMS',
                          style: TextStyle(
                            color: Color(0xFF82919C),
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Expand map',
                    onPressed: () {
                      setState(() => _mapExpanded = true);
                    },
                    icon: const Icon(Icons.open_in_full_rounded, size: 18),
                    style: IconButton.styleFrom(
                      foregroundColor: teal,
                      backgroundColor: const Color(0xFFEAF4F4),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: Stack(
              children: [
                GoogleMap(
                  initialCameraPosition: const CameraPosition(
                    target: _initialCenter,
                    zoom: 7.5,
                  ),
                  onTap: _identifyPolygon,
                  mapType: _satellite ? MapType.satellite : MapType.normal,
                  tileOverlays: _tileOverlays,
                  onMapCreated: (controller) {
                    _mapController = controller;
                  },
                  myLocationButtonEnabled: true,
                  zoomControlsEnabled: false,
                  compassEnabled: true,
                  mapToolbarEnabled: false,
                  buildingsEnabled: true,
                  rotateGesturesEnabled: true,
                  tiltGesturesEnabled: true,
                ),
                // DYNAMIC CROP INFORMATION CARD
                if (_isIdentifyingFeature ||
                    (_selectedFeature != null && _infoCardPosition != null))
                  Positioned.fill(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        const cardWidth = 235.0;
                        const cardHeight = 155.0;
                        const margin = 12.0;

                        final tapPosition =
                            _infoCardPosition ??
                            Offset(
                              constraints.maxWidth / 2,
                              constraints.maxHeight / 2,
                            );

                        // Prefer placing the card to the right of the tapped polygon.
                        double left = tapPosition.dx + margin;

                        if (left + cardWidth > constraints.maxWidth - margin) {
                          left = tapPosition.dx - cardWidth - margin;
                        }

                        // Keep the card within the map's horizontal boundaries.
                        left = left.clamp(
                          margin,
                          math.max(
                            margin,
                            constraints.maxWidth - cardWidth - margin,
                          ),
                        );

                        // Prefer below the polygon; otherwise place it above.
                        double top = tapPosition.dy + margin;

                        if (top + cardHeight > constraints.maxHeight - margin) {
                          top = tapPosition.dy - cardHeight - margin;
                        }

                        // Keep the card within the map's vertical boundaries.
                        top = top.clamp(
                          margin,
                          math.max(
                            margin,
                            constraints.maxHeight - cardHeight - margin,
                          ),
                        );

                        return Stack(
                          children: [
                            Positioned(
                              left: left,
                              top: top,
                              child: _buildFeatureInfoCard(),
                            ),
                          ],
                        );
                      },
                    ),
                  ),

                // MAP CONTROLS
                Positioned(
                  top: 12,
                  right: 12,
                  child: Column(
                    children: [
                      _mapAction(
                        icon: _satellite
                            ? Icons.map_rounded
                            : Icons.satellite_alt_rounded,
                        tooltip: _satellite ? 'Road map' : 'Satellite view',
                        onTap: () {
                          setState(() {
                            _satellite = !_satellite;
                          });
                        },
                      ),
                      const SizedBox(height: 8),
                      _mapAction(
                        icon: Icons.my_location_rounded,
                        tooltip: 'Reset map view',
                        onTap: () {
                          _mapController?.animateCamera(
                            CameraUpdate.newCameraPosition(
                              const CameraPosition(
                                target: _initialCenter,
                                zoom: 7.5,
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),

                // WMS LAYER CONTROL
                //   Positioned(top: 12, left: 12, child: _wmsControl()),

                // MAP LEGEND
                Positioned(
                  left: 12,
                  bottom: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 9,
                    ),
                    constraints: const BoxConstraints(maxWidth: 230),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.96),
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x18000000),
                          blurRadius: 12,
                          offset: Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_selectedDistrict != null)
                          _legendItem(
                            const Color(0xFFE28A32),
                            'District: $_selectedDistrict',
                          ),

                        if (_selectedBlock != null) ...[
                          if (_selectedDistrict != null)
                            const SizedBox(height: 5),
                          _legendItem(
                            const Color(0xFF2878B8),
                            'Block: $_selectedBlock',
                          ),
                        ],

                        if (_selectedBlock != null) ...[
                          const SizedBox(height: 5),
                          _legendItem(
                            const Color(0xFF24966F),
                            _selectedCrops.isEmpty
                                ? 'Crops: All crops'
                                : 'Crops: ${_selectedCrops.join(', ')}',
                          ),
                          const SizedBox(height: 5),
                          Padding(
                            padding: const EdgeInsets.only(left: 2),
                            child: Text(
                              _isLoadingPolygonCount
                                  ? 'Total polygons: Loading...'
                                  : 'Total polygons: ${_totalPolygonCount.toString()}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: ink,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

                if (expanded)
                  Positioned(
                    top: 12,
                    left: 12,
                    child: _mapAction(
                      icon: Icons.close_fullscreen_rounded,
                      tooltip: 'Collapse map',
                      onTap: () {
                        setState(() => _mapExpanded = false);
                      },
                    ),
                  ),
              ],
            ),
          ),
          if (!expanded)
            Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
              decoration: const BoxDecoration(
                color: Color(0xFFFBFCFD),
                border: Border(top: BorderSide(color: Color(0xFFEDF1F3))),
              ),
              child: Row(
                children: [
                  const Icon(Icons.place_outlined, color: teal, size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _selectedName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: ink,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    _selectedLevel,
                    style: const TextStyle(
                      color: Color(0xFF84939D),
                      fontSize: 10.5,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ==========================================================
  // WMS LAYER SWITCH + TRANSPARENCY
  // ==========================================================

  // Widget _wmsControl() {
  //   return Container(
  //     width: 190,
  //     padding: const EdgeInsets.all(10),
  //     decoration: BoxDecoration(
  //       color: Colors.white.withValues(alpha: 0.97),
  //       borderRadius: BorderRadius.circular(13),
  //       boxShadow: const [
  //         BoxShadow(
  //           color: Color(0x22000000),
  //           blurRadius: 12,
  //           offset: Offset(0, 3),
  //         ),
  //       ],
  //     ),
  //     child: Column(
  //       crossAxisAlignment: CrossAxisAlignment.start,
  //       mainAxisSize: MainAxisSize.min,
  //       children: [
  //         Row(
  //           children: [
  //             const Icon(Icons.layers_rounded, color: teal, size: 19),
  //             const SizedBox(width: 7),
  //             const Expanded(
  //               child: Text(
  //                 'Map layers',
  //                 style: TextStyle(
  //                   fontSize: 12,
  //                   fontWeight: FontWeight.w800,
  //                   color: ink,
  //                 ),
  //               ),
  //             ),
  //             Switch.adaptive(
  //               value: _showWmsLayer,
  //               activeTrackColor: teal,
  //               onChanged: _toggleWmsLayer,
  //             ),
  //           ],
  //         ),
  //         const Text(
  //           'GeoServer WMS',
  //           style: TextStyle(
  //             fontSize: 11,
  //             fontWeight: FontWeight.w600,
  //             color: Color(0xFF526572),
  //           ),
  //         ),
  //         if (_showWmsLayer) ...[
  //           const SizedBox(height: 7),
  //           Row(
  //             children: [
  //               const Expanded(
  //                 child: Text(
  //                   'Transparency',
  //                   style: TextStyle(fontSize: 10, color: Color(0xFF71818D)),
  //                 ),
  //               ),
  //               Text(
  //                 '${(_wmsTransparency * 100).round()}%',
  //                 style: const TextStyle(
  //                   fontSize: 10,
  //                   color: ink,
  //                   fontWeight: FontWeight.w700,
  //                 ),
  //               ),
  //             ],
  //           ),
  //           SliderTheme(
  //             data: SliderTheme.of(context).copyWith(
  //               trackHeight: 3,
  //               thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
  //             ),
  //             child: Slider(
  //               value: _wmsTransparency,
  //               min: 0,
  //               max: 0.8,
  //               activeColor: teal,
  //               onChanged: _updateWmsTransparency,
  //             ),
  //           ),
  //         ],
  //       ],
  //     ),
  //   );
  // }

  // ==========================================================
  // MAP ACTION BUTTON
  // ==========================================================

  Widget _mapAction({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.white,
      elevation: 3,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Icon(icon, color: ink, size: 20),
          ),
        ),
      ),
    );
  }

  // ==========================================================
  // MAIN BUILD
  // ==========================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF2F5F7),
      body: SafeArea(
        top: false,
        child: _mapExpanded
            ? _mapCard(expanded: true)
            : Column(
                children: [
                  _buildHeader(),
                  _buildFilters(),
                  Expanded(child: _mapCard()),
                ],
              ),
      ),
    );
  }
}

class GeoServerWfsApi {
  Future<int> getFeatureCount({String? cqlFilter}) async {
    final params = <String, String>{
      'service': 'WFS',
      'version': '2.0.0',
      'request': 'GetFeature',
      'typeNames': geoserverLayerName,
      'resultType': 'hits',
      if (cqlFilter != null && cqlFilter != 'INCLUDE') 'CQL_FILTER': cqlFilter,
    };

    final uri = Uri.parse(geoserverWfsUrl).replace(queryParameters: params);

    final response = await http.get(uri);

    if (response.statusCode != 200) {
      throw Exception('GeoServer error: ${response.statusCode}');
    }

    final match = RegExp(r'(?:numberMatched|numberOfFeatures)="(\d+)"')
        .firstMatch(response.body);

    if (match == null) {
      throw Exception('Polygon count not found in GeoServer response.');
    }

    return int.parse(match.group(1)!);
  }
}
