// lib/src/utils/file_parser.dart
import 'dart:convert';
import 'package:csv/csv.dart';

/// Detecta automáticamente el delimitador (coma o tabulador)
/// y devuelve una lista de mapas (header -> valor).
///
/// - Soporta archivos CSV estándar (delimitados por coma)
/// - Soporta archivos TXT con tabulador
/// - Asume que la primera fila contiene los encabezados
///
/// Ejemplo de uso:
///   final rows = parseDelimited(bytes);
///   print(rows.first['sku']); // muestra el valor de la columna 'sku'
List<Map<String, String>> parseDelimited(List<int> bytes) {
  // Decodificar el contenido en UTF-8
  final content = utf8.decode(bytes);

  // Heurística: si contiene más tabuladores que comas en la primera línea → usar tab
  final firstLine = content.split('\n').first;
  final delimiter = firstLine.contains('\t') ? '\t' : ',';

  // Convertir a lista de listas usando paquete csv
  final rows = const CsvToListConverter(
    eol: '\n',
    shouldParseNumbers: false, // mantenemos todo como String
  ).convert(
    delimiter == ',' ? content : content.replaceAll('\t', ','),
  );

  if (rows.isEmpty) return [];

  // Primera fila como headers
  final headers = rows.first.map((e) => e.toString().trim()).toList();

  // Filas restantes → Map<String, String>
  return rows.skip(1).map((row) {
    final map = <String, String>{};
    for (var i = 0; i < headers.length && i < row.length; i++) {
      map[headers[i]] = (row[i] ?? '').toString().trim();
    }
    return map;
  }).toList();
}
