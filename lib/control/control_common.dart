import 'control_models.dart';
import 'package:latlong2/latlong.dart';
import '../api/port_api.dart';
import '../api/harbour_api.dart' show HarbourApiException;
import '../widgets/area_picker.dart';
import 'package:flutter/material.dart';

export '../operations/desktop/common.dart'
    show StatusChip, MetricCard, SectionCard, HorizontalTable;

class SchemaGapNotice extends StatelessWidget {
  const SchemaGapNotice({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF7E8),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: const Color(0xFFF1D8A6)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(
          Icons.info_outline_rounded,
          color: Color(0xFF9B6A16),
          size: 19,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(color: Color(0xFF75551D), fontSize: 10),
          ),
        ),
      ],
    ),
  );
}

void showMockAction(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('$message This prototype uses local mock data.')),
  );
}

// All forms use the original picker; keep API loading and cancellation here.
Future<List<LatLng>?> pickArea(
  BuildContext context, {
  required List<LatLng> points,
  PortBoundsSource? source,
}) async {
  try {
    final bounds = await source?.getBounds() ?? <LatLng>[];
    if (!context.mounted) return null;
    final result = await showDialog<List<LatLng>>(
      context: context,
      builder: (context) => Dialog(
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
            ),
            Expanded(
              child: AreaPicker(bounds: bounds, polyPoints: List.of(points)),
            ),
          ],
        ),
      ),
    );
    if (result != null && result.isNotEmpty && result.toSet().length < 3) {
      throw const HarbourApiException('Select at least three distinct points.');
    }
    return result;
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(HarbourApiException.from(error).message)),
      );
    }
    return null;
  }
}

/// Shared searchable selection for port and vessel location fields.
class InfrastructureSelectionField extends FormField<InfrastructureRecord> {
  InfrastructureSelectionField({
    super.key,
    required PortGateway? gateway,
    required String type,
    required String label,
    super.initialValue,
    required ValueChanged<InfrastructureRecord> onChanged,
  }) : super(
         builder: (state) => InputDecorator(
           decoration: InputDecoration(
             labelText: label,
             errorText: state.errorText,
           ),
           child: Row(
             children: [
               Expanded(
                 child: Text(
                   state.value?.name ?? 'Select from your organization',
                 ),
               ),
               TextButton(
                 onPressed: () async {
                   final selected = await showDialog<InfrastructureRecord>(
                     context: state.context,
                     builder: (_) => _InfrastructurePicker(
                       gateway: gateway,
                       type: type,
                       label: label,
                     ),
                   );
                   if (selected == null || !state.mounted) return;
                   state.didChange(selected);
                   onChanged(selected);
                 },
                 child: Text(
                   '${state.value == null ? 'Choose' : 'Change'} ${label.toLowerCase()}',
                 ),
               ),
             ],
           ),
         ),
       );
}

class _InfrastructurePicker extends StatefulWidget {
  const _InfrastructurePicker({
    required this.gateway,
    required this.type,
    required this.label,
  });
  final PortGateway? gateway;
  final String type;
  final String label;
  @override
  State<_InfrastructurePicker> createState() => _InfrastructurePickerState();
}

class _InfrastructurePickerState extends State<_InfrastructurePicker> {
  final _search = TextEditingController();
  late Future<List<InfrastructureRecord>> _future = _load();
  Future<List<InfrastructureRecord>> _load() async {
    final gateway = widget.gateway;
    if (gateway == null) {
      throw const HarbourApiException(
        'Sign in to load locations from the server.',
      );
    }
    return (await gateway.loadPorts())
        .where((record) => record.type == widget.type)
        .toList();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Choose ${widget.label.toLowerCase()}'),
    content: SizedBox(
      width: 560,
      height: 420,
      child: Column(
        children: [
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Search name or identification',
              prefixIcon: Icon(Icons.search),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: FutureBuilder<List<InfrastructureRecord>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          HarbourApiException.from(snapshot.error!).message,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            _future = _load();
                          }),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  );
                }
                final query = _search.text.trim().toLowerCase();
                final records = snapshot.data!
                    .where(
                      (record) =>
                          '${record.name} ${record.identification} ${record.locationLabel}'
                              .toLowerCase()
                              .contains(query),
                    )
                    .toList();
                if (records.isEmpty) {
                  return Center(
                    child: Text(
                      'No matching ${widget.type.toLowerCase()} locations.',
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: records.length,
                  itemBuilder: (context, index) {
                    final record = records[index];
                    return ListTile(
                      key: ValueKey('facility-${record.type}-${record.id}'),
                      title: Text(record.name),
                      subtitle: Text(
                        [
                          record.locationLabel,
                          record.identification,
                          '${record.type} #${record.id}',
                        ].where((value) => value.isNotEmpty).join(' · '),
                      ),
                      onTap: () => Navigator.pop(context, record),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ],
  );
}
