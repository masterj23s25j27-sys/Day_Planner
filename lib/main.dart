import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const ink = Color(0xff151e38);
const purple = Color(0xff5944c7);
const lavender = Color(0xffeeeaff);
const paper = Color(0xfff7f7fc);
const mint = Color(0xffd8f6e9);
const categories = ['Class', 'Appointment', 'Work', 'Future work', 'Personal'];
const months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const native = MethodChannel('daymark/device');
DateTime day(DateTime value) => DateUtils.dateOnly(value);
String dateLabel(DateTime value) =>
    '${weekdays[value.weekday - 1]}, ${months[value.month - 1].substring(0, 3)} ${value.day}';

void main() {
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'MomMyLife',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: purple),
        scaffoldBackgroundColor: paper,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
      ),
      home: const Daymark(),
    ),
  );
}

class Plan {
  const Plan(this.id, this.title, this.category, this.at, this.done);
  final String id, title, category;
  final DateTime at;
  final bool done;
  factory Plan.fromJson(Map<String, dynamic> json) => Plan(
    json['id'],
    json['title'],
    json['category'],
    DateTime.parse(json['at']),
    json['done'],
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'category': category,
    'at': at.toIso8601String(),
    'done': done,
  };
}

class Daymark extends StatefulWidget {
  const Daymark({super.key});
  @override
  State<Daymark> createState() => _DaymarkState();
}

class _DaymarkState extends State<Daymark> with WidgetsBindingObserver {
  final plans = <Plan>[];
  final notes = TextEditingController();
  int tab = 0;
  DateTime selected = day(DateTime.now());
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  Map<String, dynamic> usage = {}, steps = {};
  bool deviceLoading = false;
  int usageDay = 0;
  DateTime? nextDeviceRefresh;
  String? deviceError;
  String city = '';
  Map<String, dynamic>? weather;
  String? weatherError;
  bool weatherLoading = false;
  bool ready = false;
  DateTime? focusEnd;
  Duration focusLeft = const Duration(minutes: 25);
  Timer? ticker;
  Timer? noteDelay;
  String filter = 'All';
  bool upcoming = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    restore();
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (ready &&
          tab == 2 &&
          (nextDeviceRefresh == null ||
              DateTime.now().isAfter(nextDeviceRefresh!))) {
        nextDeviceRefresh = DateTime.now().add(const Duration(seconds: 10));
        refreshDevice();
      }
      if (focusEnd == null) return;
      final left = focusEnd!.difference(DateTime.now());
      setState(() {
        focusLeft = left.isNegative ? Duration.zero : left;
        if (left.isNegative) focusEnd = null;
      });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && tab == 2) refreshDevice();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ticker?.cancel();
    noteDelay?.cancel();
    notes.dispose();
    super.dispose();
  }

  Future<void> restore() async {
    try {
      final saved =
          jsonDecode(await native.invokeMethod<String>('load') ?? '{}')
              as Map<String, dynamic>;
      if (!mounted) return;
      plans.addAll(
        (saved['plans'] as List? ?? []).map(
          (entry) => Plan.fromJson(Map<String, dynamic>.from(entry)),
        ),
      );
      notes.text = saved['notes'] as String? ?? '';
      city = saved['city'] as String? ?? '';
      if (city.isNotEmpty) forecast(city);
    } catch (_) {
      if (mounted) message('Saved data could not be loaded.');
    } finally {
      if (mounted) setState(() => ready = true);
    }
  }

  Future<void> save() async {
    try {
      await native.invokeMethod<void>(
        'save',
        jsonEncode({'plans': plans, 'notes': notes.text, 'city': city}),
      );
    } catch (_) {
      if (mounted) message('Could not save changes on this device.');
    }
  }

  void message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> edit([Plan? original]) async {
    final result = await showModalBottomSheet<Plan>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => PlanEditor(
        original: original,
        initialDay: tab == 1 ? selected : day(DateTime.now()),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      plans.removeWhere((plan) => plan.id == result.id);
      plans.add(result);
      if (tab == 1) {
        selected = day(result.at);
        month = DateTime(selected.year, selected.month);
        filter = 'All';
      }
    });
    save();
  }

  Future<void> remove(Plan plan) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this plan?'),
        content: Text(plan.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => plans.removeWhere((item) => item.id == plan.id));
    save();
  }

  Future<void> refreshDevice() async {
    if (deviceLoading) return;
    final requestedDay = usageDay;
    nextDeviceRefresh = DateTime.now().add(const Duration(seconds: 10));
    setState(() {
      deviceLoading = true;
      deviceError = null;
    });
    try {
      final results = await Future.wait([
        native.invokeMapMethod<String, dynamic>('usage', requestedDay),
        native.invokeMapMethod<String, dynamic>('steps'),
      ]);
      if (!mounted) return;
      if (requestedDay == usageDay) {
        setState(() {
          usage = results[0] ?? {};
          steps = results[1] ?? {};
        });
      }
    } catch (_) {
      if (mounted)
        setState(
          () =>
              deviceError = 'Android activity data is temporarily unavailable.',
        );
    } finally {
      if (mounted) {
        setState(() => deviceLoading = false);
        if (requestedDay != usageDay) refreshDevice();
      }
    }
  }

  Future<void> deviceAction(String method) async {
    try {
      await native.invokeMethod<void>(method);
      if (mounted && method == 'stepPermission') refreshDevice();
    } on PlatformException {
      if (mounted) message('Could not open Android settings.');
    }
  }

  Future<Map<String, dynamic>> fetch(
    String host,
    String path,
    Map<String, String> query,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client
          .getUrl(Uri.https(host, path, query))
          .timeout(const Duration(seconds: 8));
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != 200)
        throw const HttpException('Weather request failed');
      return jsonDecode(
            await response
                .transform(utf8.decoder)
                .join()
                .timeout(const Duration(seconds: 8)),
          )
          as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> forecast(String query) async {
    if (weatherLoading) return;
    setState(() {
      weatherLoading = true;
      weatherError = null;
    });
    try {
      final places = await fetch('geocoding-api.open-meteo.com', '/v1/search', {
        'name': query,
        'count': '1',
        'language': 'en',
      });
      final results = places['results'] as List?;
      if (results == null || results.isEmpty) {
        if (mounted)
          setState(() => weatherError = 'City not found. Try a nearby city.');
        return;
      }
      final place = results.first as Map<String, dynamic>;
      final data = await fetch('api.open-meteo.com', '/v1/forecast', {
        'latitude': '${place['latitude']}',
        'longitude': '${place['longitude']}',
        'current': 'temperature_2m,weather_code',
        'daily': 'weather_code,temperature_2m_max,temperature_2m_min',
        'timezone': 'auto',
        'forecast_days': '5',
      });
      if (!mounted) return;
      setState(() {
        city = query;
        weather = {
          ...data,
          'location': [
            place['name'],
            place['country'],
          ].whereType<String>().join(', '),
        };
      });
      save();
    } catch (_) {
      if (mounted)
        setState(
          () => weatherError =
              'Forecast unavailable. Check your connection and try again.',
        );
    } finally {
      if (mounted) setState(() => weatherLoading = false);
    }
  }

  String condition(int code) => switch (code) {
    0 => 'Clear',
    <= 2 => 'Partly cloudy',
    3 => 'Overcast',
    <= 48 => 'Fog',
    <= 57 => 'Drizzle',
    <= 67 => 'Rain',
    <= 77 => 'Snow',
    <= 82 => 'Showers',
    <= 86 => 'Snow showers',
    _ => 'Thunderstorms',
  };

  @override
  Widget build(BuildContext context) {
    final pages = [today, planner, activity, tools];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: paper,
        surfaceTintColor: Colors.transparent,
        title: const Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: purple,
                borderRadius: BorderRadius.all(Radius.circular(12)),
              ),
              child: Padding(
                padding: EdgeInsets.all(8),
                child: Icon(
                  Icons.dashboard_customize_rounded,
                  color: Colors.white,
                  size: 22,
                ),
              ),
            ),
            SizedBox(width: 10),
            Text(
              'MomMyLife',
              style: TextStyle(
                color: ink,
                fontSize: 24,
                fontWeight: FontWeight.w900,
                letterSpacing: -1,
              ),
            ),
          ],
        ),
        actions: [
          if (tab == 2)
            IconButton(
              tooltip: 'Refresh activity',
              onPressed: refreshDevice,
              icon: const Icon(Icons.refresh_rounded),
            ),
          const SizedBox(width: 10),
        ],
      ),
      body: !ready
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              bottom: false,
              child: ListView(
                key: PageStorageKey(tab),
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 100),
                children: pages[tab](),
              ),
            ),
      floatingActionButton: ready && tab < 2
          ? FloatingActionButton.extended(
              onPressed: () => edit(),
              backgroundColor: purple,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add),
              label: const Text('New plan'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        backgroundColor: Colors.white,
        indicatorColor: lavender,
        selectedIndex: tab,
        onDestinationSelected: (index) {
          setState(() => tab = index);
          if (index == 2) refreshDevice();
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Today',
          ),
          NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined),
            label: 'Planner',
          ),
          NavigationDestination(
            icon: Icon(Icons.insights_rounded),
            label: 'Activity',
          ),
          NavigationDestination(
            icon: Icon(Icons.widgets_outlined),
            label: 'Utilities',
          ),
        ],
      ),
    );
  }

  Widget heading(String title, String subtitle) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 34,
            height: 1.05,
            letterSpacing: -1.5,
            fontWeight: FontWeight.w900,
            color: ink,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          style: const TextStyle(color: Color(0xff535b76), fontSize: 15),
        ),
      ],
    ),
  );

  Widget section(String label) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 10),
    child: Text(
      label,
      style: const TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w800,
        color: ink,
        letterSpacing: -.4,
      ),
    ),
  );

  Widget panel(Widget child, {Color color = Colors.white}) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(22),
    ),
    child: child,
  );

  List<Plan> ordered(Iterable<Plan> items) =>
      items.toList()..sort((a, b) => a.at.compareTo(b.at));

  List<Widget> today() {
    final now = DateTime.now();
    final items = ordered(plans.where((plan) => day(plan.at) == day(now)));
    final done = items.where((plan) => plan.done).length;
    final remaining = items.length - done;
    return [
      heading('Your day', dateLabel(now)),
      Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          gradient: const LinearGradient(
            colors: [Color(0xff25234f), Color(0xff5944c7)],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.auto_awesome_rounded, color: Color(0xffccfcdf)),
            const SizedBox(height: 12),
            Text(
              '$remaining ${remaining == 1 ? 'plan' : 'plans'} left',
              style: const TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                letterSpacing: -.9,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              '$done of ${items.length} complete today',
              style: const TextStyle(color: Color(0xffe6e0ff)),
            ),
            const SizedBox(height: 16),
            LinearProgressIndicator(
              value: items.isEmpty ? 0 : done / items.length,
              borderRadius: BorderRadius.circular(10),
              minHeight: 7,
              color: const Color(0xffb4f4d4),
              backgroundColor: const Color(0xff6d60a8),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: shortcut(
              Icons.wb_sunny_outlined,
              'Weather',
              lavender,
              () => setState(() => tab = 3),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: shortcut(Icons.insights_rounded, 'Activity', mint, () {
              setState(() => tab = 2);
              refreshDevice();
            }),
          ),
        ],
      ),
      section('Today’s agenda'),
      if (items.isEmpty)
        panel(
          const Text('Your agenda is open. Add a class, appointment, or task.'),
        ),
      ...items.map(planTile),
    ];
  }

  Widget shortcut(
    IconData icon,
    String title,
    Color color,
    VoidCallback action,
  ) => Material(
    color: color,
    borderRadius: BorderRadius.circular(19),
    child: InkWell(
      onTap: action,
      borderRadius: BorderRadius.circular(19),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(icon, color: ink, size: 20),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                title,
                style: const TextStyle(color: ink, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  List<Widget> planner() {
    final start = month.weekday - 1;
    final count = DateUtils.getDaysInMonth(month.year, month.month);
    final items = ordered(
      plans.where(
        (plan) =>
            (upcoming
                ? !day(plan.at).isBefore(selected)
                : day(plan.at) == selected) &&
            (filter == 'All' || plan.category == filter),
      ),
    );
    return [
      heading('Planner', 'Classes, appointments, and tasks in one calendar.'),
      panel(
        Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  tooltip: 'Previous month',
                  onPressed: () => shiftMonth(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Flexible(
                  child: Text(
                    '${months[month.month - 1]} ${month.year}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Next month',
                  onPressed: () => shiftMonth(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            Row(
              children: weekdays
                  .map(
                    (name) => Expanded(
                      child: Center(
                        child: Text(name, style: const TextStyle(fontSize: 11)),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 6),
            for (var row = 0; row < (start + count + 6) ~/ 7; row++)
              Row(
                children: List.generate(7, (column) {
                  final number = row * 7 + column - start + 1;
                  if (number < 1 || number > count)
                    return const Expanded(child: SizedBox(height: 45));
                  final date = DateTime(month.year, month.month, number);
                  final active = date == selected;
                  final marked = plans.any((plan) => day(plan.at) == date);
                  return Expanded(
                    child: Semantics(
                      selected: active,
                      label: dateLabel(date),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => setState(() => selected = date),
                        child: Container(
                          height: 45,
                          margin: const EdgeInsets.all(1),
                          decoration: BoxDecoration(
                            color: active
                                ? purple
                                : date == day(DateTime.now())
                                ? lavender
                                : null,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                '$number',
                                style: TextStyle(
                                  color: active ? Colors.white : ink,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Container(
                                width: 4,
                                height: 4,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: !marked
                                      ? Colors.transparent
                                      : active
                                      ? Colors.white
                                      : purple,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
          ],
        ),
      ),
      Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilterChip(
            label: const Text('Upcoming'),
            selected: upcoming,
            onSelected: (value) => setState(() => upcoming = value),
          ),
          DropdownButton<String>(
            value: filter,
            onChanged: (value) => setState(() => filter = value ?? 'All'),
            items: ['All', ...categories]
                .map(
                  (label) => DropdownMenuItem(value: label, child: Text(label)),
                )
                .toList(),
          ),
        ],
      ),
      section(upcoming ? 'From ${dateLabel(selected)}' : dateLabel(selected)),
      if (items.isEmpty) panel(const Text('No plans match this view.')),
      ...items.map((plan) => planTile(plan, showDate: upcoming)),
    ];
  }

  void shiftMonth(int delta) => setState(() {
    month = DateTime(month.year, month.month + delta);
    selected = month;
  });

  Widget planTile(Plan plan, {bool showDate = false}) => Card(
    color: Colors.white,
    elevation: 0,
    margin: const EdgeInsets.only(bottom: 8),
    child: ListTile(
      contentPadding: const EdgeInsets.only(left: 5, right: 4),
      leading: Checkbox(
        value: plan.done,
        semanticLabel: 'Complete ${plan.title}',
        onChanged: (value) {
          setState(
            () => plans[plans.indexOf(plan)] = Plan(
              plan.id,
              plan.title,
              plan.category,
              plan.at,
              value ?? false,
            ),
          );
          save();
        },
      ),
      title: Text(
        plan.title,
        style: TextStyle(
          fontWeight: FontWeight.w800,
          decoration: plan.done ? TextDecoration.lineThrough : null,
        ),
      ),
      subtitle: Text(
        '${showDate ? '${dateLabel(plan.at)} · ' : ''}${TimeOfDay.fromDateTime(plan.at).format(context)} · ${plan.category}',
      ),
      onTap: () => edit(plan),
      trailing: PopupMenuButton<String>(
        onSelected: (value) => value == 'edit' ? edit(plan) : remove(plan),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'edit', child: Text('Edit')),
          PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
    ),
  );

  String durationLabel(num millis) {
    final minutes = millis ~/ 60000;
    return minutes >= 60 ? '${minutes ~/ 60}h ${minutes % 60}m' : '${minutes}m';
  }

  List<Widget> activity() {
    final allowed = usage['allowed'] == true;
    final apps = usage['apps'] as List? ?? [];
    final screens = usage['screenMillis'] as num? ?? 0;
    final stepCount = steps['count'] as int? ?? 0;
    return [
      heading('Activity', 'Android screen time and today’s steps.'),
      if (deviceLoading) const LinearProgressIndicator(),
      if (deviceError != null) panel(Text(deviceError!)),
      section('Screen time'),
      DropdownButton<int>(
        value: usageDay,
        items: List.generate(7, (offset) {
          final now = DateTime.now();
          final date = DateTime(now.year, now.month, now.day - offset);
          return DropdownMenuItem(
            value: offset,
            child: Text(offset == 0 ? 'Today' : dateLabel(date)),
          );
        }),
        onChanged: (value) {
          if (value == null || usageDay == value) return;
          setState(() {
            usageDay = value;
            usage = {};
          });
          refreshDevice();
        },
      ),
      if (!allowed && usage.isNotEmpty)
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Enable Usage Access for MomMyLife in Android settings to see device and per-app activity.',
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () => deviceAction('usageSettings'),
                child: const Text('Open Usage Access'),
              ),
            ],
          ),
        )
      else if (allowed) ...[
        panel(
          Row(
            children: [
              const Icon(Icons.phone_android_rounded, color: purple),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  usage['hasScreenEvents'] == true
                      ? '${durationLabel(screens)} screen on'
                      : 'Screen-on data unavailable for this date',
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          color: lavender,
        ),
        if (apps.isEmpty)
          panel(const Text('No foreground app activity recorded.')),
        if (apps.isNotEmpty)
          panel(
            Column(
              children: [
                for (final app in apps)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(app['label'] as String),
                    trailing: Text(durationLabel(app['millis'] as num)),
                  ),
              ],
            ),
          ),
      ],
      section('Steps'),
      panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.directions_walk_rounded, color: purple),
                const SizedBox(width: 8),
                Text(
                  steps['status'] == 'active'
                      ? '$stepCount steps'
                      : 'Step counter',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 21,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (steps['status'] == 'active') ...[
              LinearProgressIndicator(
                value: (stepCount / 8000).clamp(0.0, 1.0).toDouble(),
                borderRadius: BorderRadius.circular(8),
              ),
              const SizedBox(height: 6),
              const Text('Daily goal: 8,000 · Counts while MomMyLife is open.'),
            ] else if (steps['status'] == 'unavailable')
              const Text('This device has no hardware step counter.')
            else if (steps['status'] == 'permission') ...[
              const Text(
                'Allow physical activity access to enable step counting.',
              ),
              TextButton(
                onPressed: () => deviceAction('stepPermission'),
                child: const Text('Allow activity access'),
              ),
            ] else
              const Text(
                'Waiting for the step sensor. Walk a few steps, then refresh.',
              ),
          ],
        ),
        color: mint,
      ),
    ];
  }

  Future<void> searchCity() async {
    var input = city;
    final query = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Weather location'),
        content: TextFormField(
          initialValue: city,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(labelText: 'City'),
          onChanged: (value) => input = value,
          onFieldSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, input.trim()),
            child: const Text('Search'),
          ),
        ],
      ),
    );
    if (!mounted || query == null) return;
    if (query.length < 2) {
      message('Enter at least two letters to find a city.');
      return;
    }
    forecast(query);
  }

  List<Widget> tools() {
    final current = weather?['current'] as Map<String, dynamic>?;
    final daily = weather?['daily'] as Map<String, dynamic>?;
    final dateKeys = daily?['time'] as List? ?? [];
    final seconds = focusLeft.inSeconds;
    return [
      heading('Utilities', 'Weather, a focus timer, and quick notes.'),
      section('Weather'),
      panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.wb_sunny_outlined, color: purple),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    weather?['location'] as String? ?? 'Choose a city',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                TextButton(
                  onPressed: weatherLoading ? null : searchCity,
                  child: const Text('Search'),
                ),
                if (city.isNotEmpty)
                  IconButton(
                    tooltip: 'Refresh forecast',
                    onPressed: weatherLoading ? null : () => forecast(city),
                    icon: const Icon(Icons.refresh),
                  ),
              ],
            ),
            if (weatherLoading) const LinearProgressIndicator(),
            if (weatherError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(weatherError!),
              ),
            if (current != null) ...[
              Text(
                '${(current['temperature_2m'] as num).round()}°C',
                style: const TextStyle(
                  fontSize: 42,
                  color: ink,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(condition(current['weather_code'] as int)),
              const SizedBox(height: 8),
              for (var i = 0; i < dateKeys.length; i++)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(dateLabel(DateTime.parse(dateKeys[i] as String))),
                  subtitle: Text(condition(daily!['weather_code'][i] as int)),
                  trailing: Text(
                    '${(daily['temperature_2m_min'][i] as num).round()}° / ${(daily['temperature_2m_max'][i] as num).round()}°',
                  ),
                ),
              const Text(
                'Forecast by Open-Meteo',
                style: TextStyle(fontSize: 11),
              ),
            ],
          ],
        ),
        color: lavender,
      ),
      section('Focus timer'),
      panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}',
              style: const TextStyle(
                fontSize: 40,
                fontWeight: FontWeight.w900,
                color: ink,
              ),
            ),
            if (seconds == 0) const Text('Focus session complete.'),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: () => setState(() {
                    if (focusEnd != null) {
                      focusLeft = focusEnd!.difference(DateTime.now());
                      if (focusLeft.isNegative) focusLeft = Duration.zero;
                      focusEnd = null;
                    } else {
                      if (focusLeft == Duration.zero)
                        focusLeft = const Duration(minutes: 25);
                      focusEnd = DateTime.now().add(focusLeft);
                    }
                  }),
                  child: Text(
                    focusEnd != null
                        ? 'Pause'
                        : seconds > 0 && seconds < 1500
                        ? 'Resume'
                        : 'Start',
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    focusLeft = const Duration(minutes: 25);
                    focusEnd = null;
                  }),
                  child: const Text('Reset'),
                ),
              ],
            ),
          ],
        ),
        color: mint,
      ),
      section('Quick notes'),
      panel(
        TextField(
          controller: notes,
          minLines: 3,
          maxLines: 8,
          decoration: const InputDecoration(
            hintText: 'Write a note…',
            border: InputBorder.none,
          ),
          onChanged: (_) {
            noteDelay?.cancel();
            noteDelay = Timer(const Duration(milliseconds: 250), save);
          },
        ),
      ),
    ];
  }
}

class PlanEditor extends StatefulWidget {
  const PlanEditor({
    super.key,
    required this.original,
    required this.initialDay,
  });
  final Plan? original;
  final DateTime initialDay;

  @override
  State<PlanEditor> createState() => _PlanEditorState();
}

class _PlanEditorState extends State<PlanEditor> {
  final form = GlobalKey<FormState>();
  late final TextEditingController title = TextEditingController(
    text: widget.original?.title,
  );
  late String category = widget.original?.category ?? categories.first;
  late DateTime date = day(widget.original?.at ?? widget.initialDay);
  late TimeOfDay time = TimeOfDay.fromDateTime(
    widget.original?.at ?? DateTime.now(),
  );

  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: Form(
        key: form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.original == null ? 'New plan' : 'Edit plan',
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 15),
            TextFormField(
              controller: title,
              decoration: const InputDecoration(labelText: 'Title'),
              maxLength: 100,
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter a title'
                  : null,
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: category,
              decoration: const InputDecoration(labelText: 'Category'),
              items: categories
                  .map(
                    (label) =>
                        DropdownMenuItem(value: label, child: Text(label)),
                  )
                  .toList(),
              onChanged: (value) =>
                  setState(() => category = value ?? categories.first),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.event),
                  label: Text(dateLabel(date)),
                  onPressed: () async {
                    final result = await showDatePicker(
                      context: context,
                      initialDate: date,
                      firstDate: DateTime(1900),
                      lastDate: DateTime(2200),
                    );
                    if (mounted && result != null)
                      setState(() => date = result);
                  },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.schedule),
                  label: Text(time.format(context)),
                  onPressed: () async {
                    final result = await showTimePicker(
                      context: context,
                      initialTime: time,
                    );
                    if (mounted && result != null)
                      setState(() => time = result);
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                if (!form.currentState!.validate()) return;
                final at = DateTime(
                  date.year,
                  date.month,
                  date.day,
                  time.hour,
                  time.minute,
                );
                Navigator.pop(
                  context,
                  Plan(
                    widget.original?.id ??
                        DateTime.now().microsecondsSinceEpoch.toString(),
                    title.text.trim(),
                    category,
                    at,
                    widget.original?.done ?? false,
                  ),
                );
              },
              child: const Text('Save plan'),
            ),
          ],
        ),
      ),
    ),
  );
}
