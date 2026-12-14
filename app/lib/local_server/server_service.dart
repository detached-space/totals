import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';
import 'package:shelf_static/shelf_static.dart';
import 'network_utils.dart';
import 'handlers/accounts_handler.dart';
import 'handlers/budgets_handler.dart';
import 'handlers/transactions_handler.dart';
import 'handlers/summary_handler.dart';
import 'handlers/banks_handler.dart';
import 'handlers/categories_handler.dart';
import 'handlers/shared_accounts_handler.dart';

/// Log entry for request logging
class ServerLogEntry {
  final DateTime timestamp;
  final String method;
  final String path;
  final int statusCode;
  final String? message;
  final Duration? duration;

  ServerLogEntry({
    required this.timestamp,
    required this.method,
    required this.path,
    required this.statusCode,
    this.message,
    this.duration,
  });

  @override
  String toString() {
    final time =
        '${timestamp.hour.toString().padLeft(2, '0')}:${timestamp.minute.toString().padLeft(2, '0')}:${timestamp.second.toString().padLeft(2, '0')}';
    final durationStr =
        duration != null ? ' (${duration!.inMilliseconds}ms)' : '';
    return '[$time] $method $path → $statusCode$durationStr';
  }
}

class ServerService {
  HttpServer? _server;
  String? _localIp;
  Directory? _webappDir;

  // Request logging
  final StreamController<ServerLogEntry> _logController =
      StreamController<ServerLogEntry>.broadcast();
  final List<ServerLogEntry> _logs = [];
  static const int _maxLogs = 100;

  /// Stream of log entries
  Stream<ServerLogEntry> get logStream => _logController.stream;

  /// Get all logs
  List<ServerLogEntry> get logs => List.unmodifiable(_logs);

  /// Add a log entry
  void _addLog(ServerLogEntry entry) {
    _logs.add(entry);
    if (_logs.length > _maxLogs) {
      _logs.removeAt(0);
    }
    _logController.add(entry);
  }

  /// Clear all logs
  void clearLogs() {
    _logs.clear();
  }

  // Shared random number state
  int _currentRandomNumber = 0;
  final Random _random = Random();
  final StreamController<int> _randomNumberController =
      StreamController<int>.broadcast();

  /// Stream of random number updates
  Stream<int> get randomNumberStream => _randomNumberController.stream;

  /// Current random number
  int get currentRandomNumber => _currentRandomNumber;

  /// Generate a new random number and notify listeners
  void generateRandomNumber() {
    _currentRandomNumber = _random.nextInt(10000);
    _randomNumberController.add(_currentRandomNumber);
  }

  bool get isRunning => _server != null;

  int get port => _server?.port ?? 0;

  String? get serverUrl {
    if (_server == null || _localIp == null) return null;
    return 'http://$_localIp:${_server!.port}';
  }

  String? get localUrl {
    if (_server == null) return null;
    return 'http://localhost:${_server!.port}';
  }

  Future<void> startServer({int port = 8080}) async {
    if (_server != null) {
      print('Server already running');
      return;
    }

    _localIp = await NetworkUtils.getLocalIpAddress();
    if (_localIp == null) {
      throw Exception('Could not determine local IP address');
    }

    // Extract assets to a temporary directory
    await _extractAssetsToTemp();

    if (_webappDir == null) {
      throw Exception('Failed to extract webapp assets');
    }

    final router = Router();

    // Mount API handlers
    final accountsHandler = AccountsHandler();
    final sharedAccountsHandler = SharedAccountsHandler();
    final budgetsHandler = BudgetsHandler();
    final transactionsHandler = TransactionsHandler();
    final summaryHandler = SummaryHandler();
    final banksHandler = BanksHandler();
    final categoriesHandler = CategoriesHandler();

    router.mount('/api/accounts', accountsHandler.router.call);
    router.mount('/api/shared-accounts', sharedAccountsHandler.router.call);
    router.mount('/api/budgets', budgetsHandler.router.call);
    router.mount('/api/transactions', transactionsHandler.router.call);
    router.mount('/api/summary', summaryHandler.router.call);
    router.mount('/api/banks', banksHandler.router.call);
    router.mount('/api/categories', categoriesHandler.router.call);

    // Health check endpoint
    router.get('/health', (Request request) {
      return Response.ok('OK');
    });

    // API endpoint example
    router.get('/api/info', (Request request) {
      return Response.ok(
        '{"status": "running", "version": "1.0.0"}',
        headers: {'Content-Type': 'application/json'},
      );
    });

    // Get current random number endpoint
    router.get('/api/random', (Request request) {
      return Response.ok(
        jsonEncode({
          'number': _currentRandomNumber,
          'timestamp': DateTime.now().toIso8601String(),
        }),
        headers: {'Content-Type': 'application/json'},
      );
    });

    // Generate new random number endpoint
    router.post('/api/random/generate', (Request request) {
      generateRandomNumber();
      return Response.ok(
        jsonEncode({
          'number': _currentRandomNumber,
          'timestamp': DateTime.now().toIso8601String(),
        }),
        headers: {'Content-Type': 'application/json'},
      );
    });

    // Root endpoint — server dashboard (served even when webapp assets fail to extract)
    router.get('/', (Request request) {
      return Response.ok(
        '''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Totals Local Server</title>
  <style>
    body { font-family: system-ui, -apple-system, sans-serif; max-width: 800px; margin: 2rem auto; padding: 0 1rem; line-height: 1.6; background: #f8fafc; }
    h1 { font-size: 1.75rem; margin-bottom: 0.5rem; color: #0f172a; }
    .card { background: #fff; padding: 1.5rem; border-radius: 8px; box-shadow: 0 1px 3px rgba(0,0,0,0.1); margin: 1rem 0; border: 1px solid #e2e8f0; }
    .status { display: inline-block; padding: 0.2rem 0.6rem; border-radius: 4px; background: #dcfce7; color: #166534; font-weight: 600; font-size: 0.85rem; }
    code { background: #f1f5f9; padding: 0.1rem 0.3rem; border-radius: 3px; font-family: monospace; color: #0f172a; }
    .endpoint { margin: 0.75rem 0; padding: 0.75rem; border: 1px solid #e2e8f0; border-radius: 6px; background: #f8fafc; }
    .method { display: inline-block; padding: 0.1rem 0.5rem; border-radius: 4px; font-size: 0.8rem; font-weight: bold; }
    .get { background: #e7f3ff; color: #0765a0; }
    .note { background: #fef3c7; padding: 1rem; border-radius: 6px; margin: 1rem 0; border: 1px solid #fcd34d; }
    a { color: #0f172a; text-decoration: none; font-weight: 500; }
    a:hover { text-decoration: underline; color: #2563eb; }
  </style>
</head>
<body>
  <h1>Totals Local Server <span class="status">Running</span></h1>
  <p>Base URL: <code>http://&lt;device-ip&gt;:8080</code></p>

  <div class="card">
    <strong>Available endpoints:</strong>
    <div class="endpoint"><span class="method get">GET</span> <code>/health</code> — Health check</div>
    <div class="endpoint"><span class="method get">GET</span> <code>/api/info</code> — Server info</div>
    <div class="endpoint"><span class="method get">GET</span> <code>/api/accounts</code> — All accounts</div>
    <div class="endpoint"><span class="method get">GET</span> <code>/api/banks</code> — Supported banks</div>
    <div class="endpoint"><span class="method get">GET</span> <code>/api/categories</code> — Categories</div>
    <div class="endpoint"><span class="method get">GET</span> <code>/api/transactions</code> — Transactions</div>
    <div class="endpoint"><span class="method get">GET</span> <code>/api/summary</code> — Overall summary</div>
    <div class="endpoint"><span class="method get">GET</span> <code>/api/budgets</code> — Budgets</div>
    <div class="endpoint"><span class="method get">GET</span> <code>/api/shared-accounts</code> — Shared accounts</div>
  </div>

  <div class="card">
    <strong>API Documentation:</strong> <a href="/docs">Open /docs</a>
  </div>

  <div class="note">
    <strong>Note:</strong> The server only runs while the Totals app is open and you have tapped
    <strong>Start Server</strong> on the Web Dashboard page. Your browsing device must be on the same Wi-Fi network as the phone.
  </div>
</body>
</html>''',
        headers: {'Content-Type': 'text/html; charset=utf-8'},
      );
    });

    // API documentation endpoint (server-side fallback for the web dashboard)
    router.get('/docs', (Request request) {
      return Response.ok(
        '''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Totals Local Server API Documentation</title>
  <style>
    body { font-family: system-ui, -apple-system, sans-serif; max-width: 800px; margin: 2rem auto; padding: 0 1rem; line-height: 1.6; }
    h1 { font-size: 1.75rem; margin-bottom: 0.5rem; }
    h2 { font-size: 1.25rem; margin-top: 1.5rem; border-bottom: 1px solid #ddd; padding-bottom: 0.25rem; }
    code { background: #f4f4f4; padding: 0.1rem 0.3rem; border-radius: 3px; font-family: monospace; }
    pre { background: #f4f4f4; padding: 1rem; border-radius: 6px; overflow: auto; }
    .endpoint { margin: 1rem 0; padding: 1rem; border: 1px solid #ddd; border-radius: 6px; }
    .method { display: inline-block; padding: 0.1rem 0.5rem; border-radius: 4px; font-size: 0.85rem; font-weight: bold; }
    .get { background: #e7f3ff; color: #0765a0; }
    .post { background: #fdf3e7; color: #b45309; }
    .note { background: #fff3cd; padding: 1rem; border-radius: 6px; margin: 1rem 0; }
  </style>
</head>
<body>
  <h1>Totals Local Server API Documentation</h1>
  <p>Base URL: <code>http://&lt;device-ip&gt;:8080</code></p>
  <p>All API endpoints are prefixed with <code>/api/</code>.</p>

  <div class="note">
    <strong>Starting the server:</strong> Open the Totals app, go to the Web Dashboard page,
    and tap <strong>Start Server</strong>. Note the network URL displayed (e.g.,
    <code>http://192.168.1.100:8080</code>). Your browsing device must be on the same Wi-Fi network.
  </div>

  <h2>Endpoints</h2>

  <div class="endpoint">
    <span class="method get">GET</span> <code>/health</code>
    <p>Health check. Returns <code>OK</code> when the server is running.</p>
  </div>

  <div class="endpoint">
    <span class="method get">GET</span> <code>/api/info</code>
    <p>Server information: status and version.</p>
  </div>

  <div class="endpoint">
    <span class="method get">GET</span> <code>/api/accounts</code>
    <p>List all accounts with enriched bank information.</p>
  </div>

  <div class="endpoint">
    <span class="method get">GET</span> <code>/api/accounts/&lt;bankId&gt;/&lt;accountNumber&gt;</code>
    <p>Get a single account by bank ID and account number.</p>
  </div>

  <div class="endpoint">
    <span class="method get">GET</span> <code>/api/shared-accounts</code>
    <p>List all shared (quick-access) accounts.</p>
  </div>

  <div class="endpoint">
    <span class="method get">GET</span> <code>/api/banks</code>
    <p>List all supported banks.</p>
  </div>

  <div class="endpoint">
    <span class="method get">GET</span> <code>/api/categories</code>
    <p>List all categories. Use <code>?flow=expense</code> or <code>?flow=income</code> to filter.</p>
  </div>

  <div class="endpoint">
    <span class="method get">GET</span> <code>/api/transactions</code>
    <p>List transactions with filtering and pagination.</p>
    <p>Query params: <code>bankId</code>, <code>type</code> (CREDIT|DEBIT), <code>status</code>, <code>limit</code>, <code>offset</code>, <code>from</code>, <code>to</code></p>
  </div>

  <div class="endpoint">
    <span class="method get">GET</span> <code>/api/transactions/stats</code>
    <p>Transaction statistics grouped by bank account.</p>
  </div>

  <div class="endpoint">
    <span class="method get">GET</span> <code>/api/summary</code>
    <p>Aggregated summary across all accounts.</p>
  </div>

  <div class="endpoint">
    <span class="method get">GET</span> <code>/api/summary/by-bank</code>
    <p>Summary grouped by bank.</p>
  </div>

  <div class="endpoint">
    <span class="method get">GET</span> <code>/api/summary/by-account</code>
    <p>Summary for each individual account.</p>
  </div>

  <div class="endpoint">
    <span class="method get">GET</span> <code>/api/budgets</code>
    <p>List budgets. Query params: <code>active</code>, <code>type</code>, <code>includeStatus</code></p>
  </div>

  <p><em>For the interactive web dashboard, open the server URL in a browser (desktop recommended).</em></p>
</body>
</html>''',
        headers: {'Content-Type': 'text/html; charset=utf-8'},
      );
    });

    // Create static file handler using shelf_static
    final staticHandler = createStaticHandler(
      _webappDir!.path,
      defaultDocument: 'index.html',
      listDirectories: false,
    );

    // Cascade: try API routes first, then static files
    final cascade = Cascade()
        .add(router.call)
        .add(staticHandler)
        .add(_spaFallbackHandler); // SPA fallback for client-side routing

    final handler = const Pipeline()
        .addMiddleware(_loggingMiddleware())
        .addMiddleware(_corsMiddleware())
        .addHandler(cascade.handler);

    _server = await shelf_io.serve(handler, InternetAddress.anyIPv4, port);
    print('Server running at $serverUrl');
    print('Serving files from: ${_webappDir!.path}');
  }

  /// SPA fallback handler - serves index.html for unmatched routes
  Future<Response> _spaFallbackHandler(Request request) async {
    final indexFile = File('${_webappDir!.path}/index.html');
    if (await indexFile.exists()) {
      final content = await indexFile.readAsBytes();
      return Response.ok(
        content,
        headers: {'Content-Type': 'text/html; charset=utf-8'},
      );
    }
    return Response.notFound('Not Found');
  }

  /// Extract Flutter assets to a temporary directory for shelf_static to serve
  Future<void> _extractAssetsToTemp() async {
    final tempDir = await getTemporaryDirectory();
    _webappDir = Directory('${tempDir.path}/flutter_server_webapp');

    // Clean up existing directory if it exists
    if (await _webappDir!.exists()) {
      await _webappDir!.delete(recursive: true);
    }
    await _webappDir!.create(recursive: true);

    // List of known asset files to extract
    // You may need to update this list based on your webapp structure
    final assetFiles = await _getAssetManifest();

    for (final assetPath in assetFiles) {
      if (assetPath.startsWith('assets/webapp/')) {
        await _extractAsset(assetPath);
      }
    }
  }

  /// Get list of assets from the asset manifest
  Future<List<String>> _getAssetManifest() async {
    try {
      final manifestContent = await rootBundle.loadString('AssetManifest.json');
      final Map<String, dynamic> manifest = jsonDecode(manifestContent);
      return manifest.keys.toList();
    } catch (e) {
      print('Failed to load asset manifest: $e');
      // Fallback: try common files
      return ['assets/webapp/index.html', 'assets/webapp/vite.svg'];
    }
  }

  /// Extract a single asset to the temp directory
  Future<void> _extractAsset(String assetPath) async {
    try {
      final data = await rootBundle.load(assetPath);
      final bytes = data.buffer.asUint8List();

      // Remove 'assets/webapp/' prefix for the destination path
      final relativePath = assetPath.replaceFirst('assets/webapp/', '');
      final destFile = File('${_webappDir!.path}/$relativePath');

      // Create parent directories if needed
      await destFile.parent.create(recursive: true);

      // Write the file
      await destFile.writeAsBytes(bytes);
      print('Extracted: $assetPath -> ${destFile.path}');
    } catch (e) {
      print('Failed to extract asset $assetPath: $e');
    }
  }

  /// Logging middleware that emits to the log stream
  Middleware _loggingMiddleware() {
    return (Handler handler) {
      return (Request request) async {
        final stopwatch = Stopwatch()..start();

        try {
          final response = await handler(request);
          stopwatch.stop();

          // Log the request
          _addLog(ServerLogEntry(
            timestamp: DateTime.now(),
            method: request.method,
            path: '/${request.url.path}',
            statusCode: response.statusCode,
            duration: stopwatch.elapsed,
          ));

          return response;
        } catch (e) {
          stopwatch.stop();

          _addLog(ServerLogEntry(
            timestamp: DateTime.now(),
            method: request.method,
            path: '/${request.url.path}',
            statusCode: 500,
            message: e.toString(),
            duration: stopwatch.elapsed,
          ));

          rethrow;
        }
      };
    };
  }

  /// CORS middleware for development
  Middleware _corsMiddleware() {
    return (Handler handler) {
      return (Request request) async {
        // Handle preflight requests
        if (request.method == 'OPTIONS') {
          return Response.ok('', headers: _corsHeaders);
        }

        final response = await handler(request);
        return response.change(headers: _corsHeaders);
      };
    };
  }

  Map<String, String> get _corsHeaders => {
        'Access-Control-Allow-Origin': '*',
        'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS',
        'Access-Control-Allow-Headers':
            'Origin, Content-Type, Accept, Authorization',
      };

  Future<void> stopServer() async {
    if (_server == null) {
      print('Server not running');
      return;
    }

    await _server!.close(force: true);
    _server = null;
    _localIp = null;

    // Clean up temp directory
    if (_webappDir != null && await _webappDir!.exists()) {
      try {
        await _webappDir!.delete(recursive: true);
        print('Cleaned up temp webapp directory');
      } catch (e) {
        print('Failed to clean up temp directory: $e');
      }
    }
    _webappDir = null;

    print('Server stopped');
  }

  void dispose() {
    _randomNumberController.close();
    _logController.close();
  }
}
