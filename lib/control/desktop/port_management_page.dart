import 'package:latlong2/latlong.dart';

import '../../api/storage_api.dart';
import '../../widgets/area_picker.dart';
import 'storage_dialogs.dart';

import '../../api/port_api.dart';
import '../../api/harbour_api.dart' show HarbourApiException;
import 'package:flutter/material.dart';
import '../control_models.dart';
import '../control_common.dart';
import '../../administration/action_dialog.dart';

/// Port hierarchy backed by the current tenant, with a separate offline preview.
class PortManagementPage extends StatefulWidget {
  const PortManagementPage({
    super.key,
    required this.records,
    required this.onChanged,
    this.storage = false,
    this.onRefresh,
    this.gateway,
    this.storageGateway,
    this.connected = false,
  });
  final List<InfrastructureRecord> records;
  final ValueChanged<List<InfrastructureRecord>> onChanged;
  final bool storage;
  final PortGateway? gateway;
  final StorageGateway? storageGateway;
  final bool connected;
  final Future<void> Function()? onRefresh;
  @override
  State<PortManagementPage> createState() => _PortManagementPageState();
}

class _PortManagementPageState extends State<PortManagementPage> {
  late List<InfrastructureRecord> _records = widget.records;
  int? _selectedPortId;
  String _query = '';
  bool _refreshing = false;
  String? _loadError;
  int _loadVersion = 0;
  bool get _live =>
      widget.connected ||
          widget.gateway != null ||
          widget.storageGateway != null;

  @override
  void initState() {
    super.initState();
    if (_live) {
      _records = [];
      _loadRecords();
    }
  }

  Future<void> _loadRecords() async {
    final gateway = widget.storage ? widget.storageGateway : widget.gateway;
    if (gateway == null) return;
    final version = ++_loadVersion;
    setState(() {
      _refreshing = true;
      _loadError = null;
    });
    try {
      final records = widget.storage
          ? await widget.storageGateway!.listStorages()
          : await widget.gateway!.loadPorts();
      if (!mounted ||
          version != _loadVersion ||
          !identical(
            widget.storage ? widget.storageGateway : widget.gateway,
            gateway,
          )) {
        return;
      }
      setState(() => _records = records);
    } catch (error) {
      if (mounted && version == _loadVersion) {
        setState(() => _loadError = HarbourApiException.from(error).message);
      }
    } finally {
      if (mounted && version == _loadVersion) {
        setState(() => _refreshing = false);
      }
    }
  }

  Future<void> _storageForm({
    InfrastructureRecord? record,
    bool contents = false,
  }) async {
    final gateway = widget.storageGateway!;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => StorageEditor(
        gateway: gateway,
        record: record,
        contents: contents,
        boundsSource: widget.gateway is PortBoundsSource
            ? widget.gateway as PortBoundsSource
            : null,
      ),
    );
    if (saved == true && mounted && identical(widget.storageGateway, gateway)) {
      await _loadRecords();
    }
  }

  Future<void> _deleteStorage(InfrastructureRecord record) async {
    final gateway = widget.storageGateway!;
    final deleted = await showDialog<bool>(
      context: context,
      builder: (_) => ActionDialog(
        title: 'Delete ${record.type}?',
        submitLabel: 'Delete',
        fields: [Text('Delete "${record.name}" from the active storage list?')],
        submit: () => gateway.deleteStorage(record),
      ),
    );
    if (deleted == true &&
        mounted &&
        identical(widget.storageGateway, gateway)) {
      await _loadRecords();
    }
  }

  Future<void> _serverForm(
      String type, {
        InfrastructureRecord? record,
        InfrastructureRecord? parent,
      }) async {
    final gateway = widget.gateway!;
    final name = TextEditingController(text: record?.name ?? '');
    final identification = TextEditingController(
      text: record?.identification ?? '',
    );
    final dwt = TextEditingController(
      text: record?.maximumDwt?.toString() ?? '',
    );
    final length = TextEditingController(
      text: record?.maximumLength?.toString() ?? '',
    );
    final draft = TextEditingController(
      text: record?.maximumDraft?.toString() ?? '',
    );
    var terminalType = record?.terminalType ?? 'Cargo';
    String? number(String? value, {bool required = false}) {
      if (value == null || value.trim().isEmpty) {
        return required ? 'This field is required.' : null;
      }
      final parsed = int.tryParse(value.trim());
      final min = type == 'Channel' ? 2 : 1;
      return parsed == null || parsed < min || parsed > 2147483647
          ? 'Enter a whole number from $min to 2147483647.'
          : null;
    }

    List<LatLng> polyPoints = record?.area != null
        ? convertFromGeoJsonMultiPolygon(record!.area!) ?? []
        : [];

    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => ActionDialog(
        title: record == null
            ? (type == 'Port' ? 'Create port' : 'Add $type')
            : 'Edit $type',
        submitLabel: record == null ? 'Create' : 'Save changes',
        controllers: [name, identification, dwt, length, draft],
        fields: [
          if (type != 'Port')
            Text('Parent: ${parent?.name ?? record?.locationLabel}'),
          TextFormField(
            controller: name,
            decoration: const InputDecoration(labelText: 'Name'),
            validator: requiredText,
          ),
          if (type == 'Terminal')
            DropdownButtonFormField<String>(
              initialValue: terminalType,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Terminal type'),
              items: [
                'Cargo',
                'Passenger',
              ].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
              onChanged: (v) {
                if (v != null) terminalType = v;
              },
            )
          else
            TextFormField(
              controller: identification,
              decoration: InputDecoration(
                labelText: type == 'Port' ? 'Callsign' : 'Identification',
              ),
              validator: (v) {
                final required = requiredText(v);
                if (required != null) return required;
                return (type == 'Port' || type == 'Wharf') &&
                    v!.trim().length < 2
                    ? 'Enter at least 2 characters.'
                    : null;
              },
            ),
          TextButton(
            onPressed: () async {
              final selected = await pickArea(
                context,
                points: polyPoints,
                source: gateway is PortBoundsSource
                    ? gateway as PortBoundsSource
                    : null,
              );
              if (selected != null) polyPoints = selected;
            },
            child: const Text('Choose area'),
          ),
          if (type == 'Berth')
            TextFormField(
              controller: dwt,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Maximum DWT'),
              validator: (v) => number(v, required: true),
            ),
          if (type == 'Channel' || type == 'Anchorage') ...[
            TextFormField(
              controller: length,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Maximum length (m, optional)',
              ),
              validator: number,
            ),
            TextFormField(
              controller: draft,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Maximum draft depth (m, optional)',
              ),
              validator: number,
            ),
          ],
        ],
        submit: () => gateway.saveFacility(
          InfrastructureRecord(
            id: record?.id ?? 0,
            type: type,
            name: name.text.trim(),
            identification: type == 'Terminal'
                ? terminalType
                : identification.text.trim(),
            locationLabel: parent?.name ?? record?.locationLabel ?? '—',
            area: convertGeoJsonMultiPolygon(polyPoints),
            parentId: parent?.id ?? record?.parentId,
            parentType: parent?.type ?? record?.parentType,
            terminalType: type == 'Terminal' ? terminalType : null,
            maximumDwt: int.tryParse(dwt.text.trim()),
            maximumLength: int.tryParse(length.text.trim()),
            maximumDraft: int.tryParse(draft.text.trim()),
            currentUsage: 0,
            usageLimit: 0,
          ),
          create: record == null,
        ),
      ),
    );
    // A refresh failure must not turn a successful create into a duplicate retry.
    if (saved == true && mounted && identical(gateway, widget.gateway)) {
      await _loadRecords();
    }
  }

  Future<void> _serverDelete(InfrastructureRecord record) async {
    final gateway = widget.gateway!;
    final children = _records.where((r) => r.isChildOf(record)).toList();
    if (children.isNotEmpty) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Remove child facilities first'),
          content: Text(
            '${record.name} still contains ${children.length} linked facility(s). Remove or reassign them first.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      return;
    }
    final deleted = await showDialog<bool>(
      context: context,
      builder: (_) => ActionDialog(
        title: 'Delete ${record.type}?',
        submitLabel: 'Delete',
        fields: [
          Text(
            'Delete "${record.name}"? This record will no longer appear in the active port list.',
          ),
        ],
        submit: () => gateway.deleteFacility(record),
      ),
    );
    if (deleted == true && mounted && identical(gateway, widget.gateway)) {
      await _loadRecords();
    }
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    if (_live) {
      await _loadRecords();
      return;
    }
    if (widget.onRefresh == null) return;
    setState(() => _refreshing = true);
    try {
      await widget.onRefresh!();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not refresh records: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  void didUpdateWidget(covariant PortManagementPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.storageGateway, widget.storageGateway) ||
        !identical(oldWidget.gateway, widget.gateway) ||
        oldWidget.connected != widget.connected) {
      _loadVersion++;
      _selectedPortId = null;
      _records = _live ? [] : widget.records;
      _loadRecords();
    }
    if (!_live && !identical(oldWidget.records, widget.records)) {
      _records = widget.records;
    }
  }

  static const storageTypes = {'Warehouse', 'Container Yard', 'Liquid Tank'};
  Future<void> _edit(InfrastructureRecord record) async {
    if (_live && widget.storage) {
      await _storageForm(record: record);
      return;
    }
    if (_live) {
      await _serverForm(record.type, record: record);
      return;
    }
    final name = TextEditingController(text: record.name),
        identification = TextEditingController(text: record.identification);
    await showDialog<bool>(
      context: context,
      builder: (_) => ActionDialog(
        title: 'Edit ${record.type} · preview',
        controllers: [name, identification],
        submitLabel: 'Apply to preview',
        fields: [
          const Text('Preview only. These changes are not sent to the server.'),
          TextFormField(
            controller: name,
            decoration: const InputDecoration(labelText: 'Name'),
            validator: requiredText,
          ),
          TextFormField(
            controller: identification,
            decoration: const InputDecoration(labelText: 'Identification'),
            validator: requiredText,
          ),
          Text('Parent / location: ${record.locationLabel}'),
        ],
        submit: () async {
          // Keep the preview hierarchy intact when a parent name changes.
          final updated = _records
              .map(
                (r) => InfrastructureRecord(
              id: r.id,
              type: r.type,
              name: (r.type == record.type && r.id == record.id)
                  ? name.text
                  : r.name,
              identification: (r.type == record.type && r.id == record.id)
                  ? identification.text
                  : r.identification,
              locationLabel: r.locationLabel == record.name
                  ? name.text
                  : r.locationLabel,
              area: r.area,
              currentUsage: r.currentUsage,
              usageLimit: r.usageLimit,
            ),
          )
              .toList();
          setState(() => _records = updated);
          widget.onChanged(updated);
        },
      ),
    );
  }

  void _publish(List<InfrastructureRecord> records) {
    setState(() => _records = records);
    widget.onChanged(records);
  }

  String? _validateName(String? value, {InfrastructureRecord? current}) {
    final error = requiredText(value);
    if (error != null) return error;
    if (_live) return null;
    // Preview records identify parents by name, so ambiguous names are not allowed.
    if (_records.any(
          (r) =>
      !(r.id == current?.id && r.type == current?.type) &&
          r.name.trim().toLowerCase() == value!.trim().toLowerCase(),
    )) {
      return 'This name is already used by another facility.';
    }
    return null;
  }

  void _save(
      InfrastructureRecord record,
      String name,
      String identification,
      String location,
      ) {
    _publish(
      _records.map((r) {
        final editing = r.id == record.id && r.type == record.type;
        return InfrastructureRecord(
          id: r.id,
          type: r.type,
          name: editing ? name : r.name,
          identification: editing ? identification : r.identification,
          locationLabel: editing
              ? location
              : r.locationLabel == record.name
              ? name
              : r.locationLabel,
          area: r.area,
          currentUsage: r.currentUsage,
          usageLimit: r.usageLimit,
        );
      }).toList(),
    );
  }

  Future<void> _add(InfrastructureRecord parent, String type) async {
    if (_live) {
      await _serverForm(type, parent: parent);
      return;
    }
    final name = TextEditingController();
    final identification = TextEditingController();
    await showDialog<bool>(
      context: context,
      builder: (_) => ActionDialog(
        title: 'Add $type',
        controllers: [name, identification],
        submitLabel: 'Add to preview',
        fields: [
          Text('Parent: ${parent.name}'),
          TextFormField(
            controller: name,
            style: const TextStyle(fontSize: 17),
            decoration: const InputDecoration(labelText: 'Name'),
            validator: (value) => _validateName(value),
          ),
          TextFormField(
            controller: identification,
            style: const TextStyle(fontSize: 17),
            decoration: const InputDecoration(labelText: 'Identification'),
            validator: requiredText,
          ),
        ],
        submit: () async {
          final id =
              _records.fold<int>(0, (max, r) => r.id > max ? r.id : max) + 1;
          _publish([
            ..._records,
            InfrastructureRecord(
              id: id,
              type: type,
              name: name.text.trim(),
              identification: identification.text.trim(),
              locationLabel: parent.name,
              area: null,
              currentUsage: 0,
              usageLimit: 0,
            ),
          ]);
        },
      ),
    );
  }

  Future<void> _delete(InfrastructureRecord record) async {
    if (_live) {
      await _serverDelete(record);
      return;
    }
    final children = _records
        .where(
          (r) =>
      r.locationLabel == record.name &&
          !(r.type == record.type && r.id == record.id),
    )
        .toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          children.isEmpty
              ? 'Delete ${record.type}?'
              : 'Remove child facilities first',
        ),
        content: Text(
          children.isEmpty
              ? 'Remove "${record.name}" from this preview?'
              : '${record.name} still contains ${children.length} facility(s), including any linked storage. Remove or reassign them before deleting this ${record.type.toLowerCase()}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(children.isEmpty ? 'Cancel' : 'Close'),
          ),
          if (children.isEmpty)
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete'),
            ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    _publish(
      _records
          .where((r) => !(r.type == record.type && r.id == record.id))
          .toList(),
    );
  }

  Future<void> _create() async {
    if (_live && widget.storage) {
      await _storageForm();
      return;
    }
    if (_live) {
      await _serverForm('Port');
      return;
    }
    final storage = widget.storage;
    final name = TextEditingController();
    final identification = TextEditingController();
    final location = TextEditingController();
    final capacity = TextEditingController(text: '0');
    var type = storage ? 'Warehouse' : 'Port';
    InfrastructureRecord? parent;
    final wharfs = _records.where((r) => r.type == 'Wharf').toList();
    await showDialog<bool>(
      context: context,
      builder: (_) => ActionDialog(
        title: storage ? 'Create storage' : 'Create port',
        submitLabel: 'Create in preview',
        controllers: [name, identification, location, capacity],
        fields: [
          const Text(
            'Preview only. Changes remain in this sign-in and are not sent to the server.',
          ),
          if (storage)
            DropdownButtonFormField<String>(
              initialValue: type,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Storage type'),
              items: storageTypes
                  .map(
                    (value) =>
                    DropdownMenuItem(value: value, child: Text(value)),
              )
                  .toList(),
              onChanged: (value) {
                if (value != null) type = value;
              },
            ),
          TextFormField(
            controller: name,
            decoration: const InputDecoration(labelText: 'Name'),
            validator: (value) => _validateName(value),
          ),
          TextFormField(
            controller: identification,
            decoration: const InputDecoration(labelText: 'Identification'),
            validator: requiredText,
          ),
          if (storage) ...[
            if (wharfs.isEmpty)
              const Text(
                'Create a wharf in Port details before adding storage.',
              ),
            DropdownButtonFormField<InfrastructureRecord>(
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Wharf'),
              items: wharfs
                  .map((r) => DropdownMenuItem(value: r, child: Text(r.name)))
                  .toList(),
              onChanged: (value) => parent = value,
              validator: (value) => value == null ? 'Select a wharf.' : null,
            ),
            TextFormField(
              controller: capacity,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Capacity'),
              validator: (value) {
                final number = int.tryParse(value?.trim() ?? '');
                return number == null || number < 0
                    ? 'Enter a whole number of zero or more.'
                    : null;
              },
            ),
          ] else
            TextFormField(
              controller: location,
              decoration: const InputDecoration(labelText: 'Location'),
              validator: requiredText,
            ),
        ],
        submit: () async {
          final id =
              _records.fold<int>(0, (max, r) => r.id > max ? r.id : max) + 1;
          _publish([
            ..._records,
            InfrastructureRecord(
              id: id,
              type: type,
              name: name.text.trim(),
              identification: identification.text.trim(),
              locationLabel: storage ? parent!.name : location.text.trim(),
              area: null,
              currentUsage: 0,
              usageLimit: storage ? int.parse(capacity.text.trim()) : 0,
            ),
          ]);
        },
      ),
    );
  }

  void _openRecord(InfrastructureRecord record) {
    if (widget.storage) {
      _edit(record);
    } else {
      setState(() => _selectedPortId = record.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_live &&
        (widget.storage
            ? widget.storageGateway == null
            : widget.gateway == null)) {
      return Center(
        child: Text(
          '${widget.storage ? 'Storage' : 'Port'} service is not available for this connection.',
        ),
      );
    }
    final query = _query.trim().toLowerCase();
    final selected = widget.storage
        ? null
        : _records
        .where((r) => r.type == 'Port' && r.id == _selectedPortId)
        .firstOrNull;
    final records = _records
        .where(
          (r) =>
      widget.storage ? storageTypes.contains(r.type) : r.type == 'Port',
    )
        .where(
          (r) => '${r.name} ${r.identification} ${r.type} ${r.locationLabel}'
          .toLowerCase()
          .contains(query),
    )
        .toList();
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        if (!_live)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'UI preview · sample infrastructure data. Changes remain in this sign-in only; the server connection will be added later.',
              ),
            ),
          ),
        if (!_live) const SizedBox(height: 16),
        if (_loadError != null) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Could not load ${widget.storage ? 'storage' : 'ports'}: $_loadError',
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _refreshing ? null : _refresh,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        SizedBox(
          height: 3,
          child: _refreshing
              ? const LinearProgressIndicator(minHeight: 3)
              : null,
        ),
        if (selected != null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _selectedPortId = null),
              icon: const Icon(Icons.arrow_back),
              label: const Text('Back to ports'),
            ),
          ),
          const SizedBox(height: 12),
          _PortDetails(
            key: ValueKey('port-hierarchy-${selected.id}'),
            record: selected,
            records: _records,
            onEdit: _live ? _edit : null,
            onSave: _save,
            onAdd: _add,
            onDelete: _delete,
            validateName: _validateName,
          ),
        ] else
          SectionCard(
            title: widget.storage ? 'Storage facilities' : 'Ports',
            subtitle: '${records.length} record(s)',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (!widget.storage || !_live)
                      SizedBox(
                        width: 360,
                        child: TextFormField(
                          initialValue: _query,
                          onChanged: (value) => setState(() => _query = value),
                          decoration: InputDecoration(
                            hintText: widget.storage
                                ? 'Search storage, identification or location'
                                : 'Search port, identification or location',
                            prefixIcon: const Icon(Icons.search_rounded),
                          ),
                        ),
                      ),
                    FilledButton.icon(
                      onPressed: _create,
                      icon: const Icon(Icons.add),
                      label: Text(
                        widget.storage ? 'Create storage' : 'Create port',
                      ),
                    ),
                    IconButton.filledTonal(
                      tooltip: !_live && widget.onRefresh == null
                          ? 'Refresh unavailable: server connection has not been added'
                          : widget.storage
                          ? 'Refresh storage'
                          : 'Refresh ports',
                      onPressed:
                      (!_live && widget.onRefresh == null) || _refreshing
                          ? null
                          : _refresh,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (records.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No records.'),
                  ),
                HorizontalTable(
                  table: DataTable(
                    showCheckboxColumn: false,
                    columns: [
                      const DataColumn(label: Text('ID')),
                      if (widget.storage) const DataColumn(label: Text('TYPE')),
                      const DataColumn(label: Text('NAME')),
                      if (!(_live && widget.storage))
                        DataColumn(
                          label: Text(_live ? 'CALLSIGN' : 'IDENTIFICATION'),
                        ),
                      if (!_live || widget.storage)
                        const DataColumn(label: Text('PARENT / LOCATION')),
                      if (widget.storage)
                        DataColumn(
                          label: Text(
                            _live ? 'CONTENTS / CAPACITY' : 'USAGE / CAPACITY',
                          ),
                        ),
                      const DataColumn(label: Text('ACTION')),
                    ],
                    rows: records
                        .map(
                          (record) => DataRow(
                        onSelectChanged: (_) => _openRecord(record),
                        cells: [
                          DataCell(Text('${record.id}')),
                          if (widget.storage)
                            DataCell(
                              StatusChip(
                                label: record.type,
                                color: const Color(0xFF397BC5),
                              ),
                            ),
                          DataCell(
                            Text(
                              record.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (!(_live && widget.storage))
                            DataCell(Text(record.identification)),
                          if (!_live || widget.storage)
                            DataCell(Text(record.locationLabel)),
                          if (widget.storage)
                            DataCell(
                              Text(
                                _live
                                    ? (record.type == 'Liquid Tank'
                                    ? '${record.usageLimit} L capacity'
                                    : '${record.currentUsage} ${record.type == 'Warehouse' ? 'cargo records' : 'containers'}')
                                    : '${record.currentUsage} / ${record.usageLimit}',
                              ),
                            ),
                          if (_live && widget.storage)
                            DataCell(
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Edit ${record.type}',
                                    icon: const Icon(Icons.edit_outlined),
                                    onPressed: () => _edit(record),
                                  ),
                                  if (record.type != 'Liquid Tank')
                                    IconButton(
                                      tooltip: record.type == 'Warehouse'
                                          ? 'Manage cargos'
                                          : 'Manage containers',
                                      icon: const Icon(
                                        Icons.inventory_2_outlined,
                                      ),
                                      onPressed: () => _storageForm(
                                        record: record,
                                        contents: true,
                                      ),
                                    ),
                                  IconButton(
                                    tooltip: 'Delete ${record.type}',
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () => _deleteStorage(record),
                                  ),
                                ],
                              ),
                            )
                          else
                            DataCell(
                              IconButton(
                                tooltip: widget.storage
                                    ? 'Edit ${record.type}'
                                    : 'View port',
                                icon: Icon(
                                  widget.storage
                                      ? Icons.edit_outlined
                                      : Icons.visibility_outlined,
                                ),
                                onPressed: () => _openRecord(record),
                              ),
                            ),
                        ],
                      ),
                    )
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _PortDetails extends StatefulWidget {
  const _PortDetails({
    super.key,
    required this.record,
    required this.records,
    required this.onSave,
    required this.onAdd,
    required this.onDelete,
    required this.validateName,
    this.ancestors = const {},
    this.onEdit,
  });
  final InfrastructureRecord record;
  final List<InfrastructureRecord> records;
  final void Function(InfrastructureRecord, String, String, String) onSave;
  final Future<void> Function(InfrastructureRecord, String) onAdd;
  final Future<void> Function(InfrastructureRecord) onDelete;
  final String? Function(String?, {InfrastructureRecord? current}) validateName;
  final Set<String> ancestors;
  final Future<void> Function(InfrastructureRecord)? onEdit;
  @override
  State<_PortDetails> createState() => _PortDetailsState();
}

class _PortDetailsState extends State<_PortDetails> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.record.name);
  late final _identification = TextEditingController(
    text: widget.record.identification,
  );
  late final _location = TextEditingController(
    text: widget.record.locationLabel,
  );
  bool _editing = false;
  late bool _expanded = widget.record.type == 'Port';

  void _reset() {
    _name.text = widget.record.name;
    _identification.text = widget.record.identification;
    _location.text = widget.record.locationLabel;
  }

  @override
  void didUpdateWidget(covariant _PortDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_editing) _reset();
    // Parent renames must not be overwritten by an open child's draft.
    if (widget.record.type != 'Port') {
      _location.text = widget.record.locationLabel;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _identification.dispose();
    _location.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final path = {...widget.ancestors, '${record.type}:${record.id}'};
    final children = widget.records
        .where(
          (r) =>
      r.type != 'Port' &&
          !_PortManagementPageState.storageTypes.contains(r.type) &&
          r.isChildOf(record) &&
          !path.contains('${r.type}:${r.id}'),
    )
        .toList();
    final childTypes = switch (record.type) {
      'Port' => const ['Terminal', 'Channel', 'Anchorage'],
      'Terminal' => const ['Wharf'],
      'Wharf' => const ['Berth'],
      _ => const <String>[],
    };
    final colors = Theme.of(context).colorScheme;
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(
        color: _editing
            ? colors.primary.withValues(alpha: 0.35)
            : const Color(0xFFE4EAF1),
      ),
    );
    final fieldDecoration = InputDecoration(
      filled: true,
      fillColor: _editing ? Colors.white : const Color(0xFFF7F9FC),
      floatingLabelBehavior: FloatingLabelBehavior.always,
      labelStyle: const TextStyle(
        color: Color(0xFF667788),
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
      floatingLabelStyle: TextStyle(
        color: _editing ? colors.primary : const Color(0xFF667788),
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
      prefixIconColor: _editing ? colors.primary : const Color(0xFF82909D),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: fieldBorder.copyWith(
        borderSide: BorderSide(
          color: _editing ? colors.primary : const Color(0xFFB7C7D5),
          width: _editing ? 1.5 : 1,
        ),
      ),
      errorBorder: fieldBorder.copyWith(
        borderSide: BorderSide(color: colors.error),
      ),
      focusedErrorBorder: fieldBorder.copyWith(
        borderSide: BorderSide(color: colors.error, width: 1.5),
      ),
    );
    return Card(
      key: PageStorageKey('facility-state-${record.type}-${record.id}'),
      child: ExpansionTile(
        key: ValueKey('facility-${record.type}-${record.id}'),
        initiallyExpanded: _expanded,
        maintainState: false,
        onExpansionChanged: (value) {
          // Restoring nested tiles can notify while the tree is building.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _expanded != value) {
              setState(() => _expanded = value);
            }
          });
        },
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        childrenPadding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
        leading: Icon(
          _expanded ? Icons.folder_open_outlined : Icons.folder_outlined,
          color: colors.primary,
        ),
        title: Text(
          record.name,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        subtitle: Text('${record.type} · ${children.length} child facilities'),
        children: [
          if (_editing)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: StatusChip(label: 'Editing', color: colors.primary),
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Form(
                key: _form,
                // Separate input scroll offsets from the expansion state in PageStorage.
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      key: const PageStorageKey('name-field'),
                      controller: _name,
                      readOnly: !_editing,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1C2E3D),
                      ),
                      decoration: fieldDecoration.copyWith(
                        labelText: 'Name',
                        prefixIcon: const Icon(
                          Icons.business_outlined,
                          size: 21,
                        ),
                      ),
                      validator: (value) =>
                          widget.validateName(value, current: record),
                    ),
                    const SizedBox(height: 20),
                    TextFormField(
                      key: const PageStorageKey('identification-field'),
                      controller: _identification,
                      readOnly: !_editing,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1C2E3D),
                      ),
                      decoration: fieldDecoration.copyWith(
                        labelText: widget.onEdit == null
                            ? 'Identification'
                            : record.type == 'Port'
                            ? 'Callsign'
                            : record.type == 'Terminal'
                            ? 'Terminal type'
                            : 'Identification',
                        prefixIcon: const Icon(Icons.tag, size: 21),
                      ),
                      validator: requiredText,
                    ),
                    if (widget.onEdit == null || record.type != 'Port') ...[
                      const SizedBox(height: 20),
                      TextFormField(
                        key: const PageStorageKey('location-field'),
                        controller: _location,
                        readOnly: !_editing || record.type != 'Port',
                        style: const TextStyle(
                          fontSize: 16,
                          color: Color(0xFF536273),
                        ),
                        decoration: fieldDecoration.copyWith(
                          fillColor: record.type != 'Port'
                              ? const Color(0xFFF7F9FC)
                              : fieldDecoration.fillColor,
                          prefixIcon: Icon(
                            record.type == 'Port'
                                ? Icons.location_on_outlined
                                : Icons.account_tree_outlined,
                            size: 21,
                          ),
                          labelText: record.type == 'Port'
                              ? 'Location'
                              : 'Parent',
                          suffixIcon: record.type != 'Port'
                              ? const Icon(Icons.lock_outline, size: 18)
                              : null,
                        ),
                        validator: requiredText,
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.onEdit != null) ...[
                const SizedBox(height: 20),
                if (record.maximumDwt != null)
                  Text('Maximum DWT: ${record.maximumDwt}'),
                if (record.maximumLength != null)
                  Text('Maximum length: ${record.maximumLength} m'),
                if (record.maximumDraft != null)
                  Text('Maximum draft depth: ${record.maximumDraft} m'),
              ],
              const SizedBox(height: 20),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (_editing) ...[
                    FilledButton.icon(
                      onPressed: () {
                        if (!_form.currentState!.validate()) return;
                        widget.onSave(
                          record,
                          _name.text.trim(),
                          _identification.text.trim(),
                          _location.text.trim(),
                        );
                        setState(() => _editing = false);
                      },
                      icon: const Icon(Icons.check),
                      label: const Text('Save changes'),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _editing = false;
                          _reset();
                        });
                        _form.currentState?.reset();
                      },
                      child: const Text('Cancel'),
                    ),
                  ] else ...[
                    OutlinedButton.icon(
                      onPressed: widget.onEdit != null
                          ? () => widget.onEdit!(record)
                          : () => setState(() => _editing = true),
                      icon: const Icon(Icons.edit_outlined),
                      label: Text('Edit ${record.type}'),
                    ),
                    for (final type in childTypes)
                      OutlinedButton.icon(
                        onPressed: () => widget.onAdd(record, type),
                        icon: const Icon(Icons.add),
                        label: Text('Add $type'),
                      ),
                    if (record.type != 'Port' || widget.onEdit != null)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: colors.error,
                        ),
                        onPressed: () => widget.onDelete(record),
                        icon: const Icon(Icons.delete_outline),
                        label: Text('Delete ${record.type}'),
                      ),
                  ],
                ],
              ),
              if (childTypes.isNotEmpty) ...[
                const SizedBox(height: 18),
                if (children.isEmpty)
                  Text(
                    'No child facilities yet.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
              for (final child in children)
                Container(
                  key: ValueKey('branch-${child.type}-${child.id}'),
                  decoration: const BoxDecoration(
                    border: Border(
                      left: BorderSide(color: Color(0xFFCDDCE2), width: 1.5),
                    ),
                  ),
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 28),
                        child: SizedBox(
                          width: 16,
                          child: Divider(height: 1, color: Color(0xFFCDDCE2)),
                        ),
                      ),
                      Expanded(
                        child: _PortDetails(
                          key: ValueKey('node-${child.type}-${child.id}'),
                          record: child,
                          records: widget.records,
                          ancestors: path,
                          onEdit: widget.onEdit,
                          onSave: widget.onSave,
                          onAdd: widget.onAdd,
                          onDelete: widget.onDelete,
                          validateName: widget.validateName,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
