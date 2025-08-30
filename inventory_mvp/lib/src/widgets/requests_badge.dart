import 'package:flutter/material.dart';
import '../services/requests_service.dart';


class RequestsBadgeButton extends StatelessWidget {
final VoidCallback onTap;
const RequestsBadgeButton({super.key, required this.onTap});


@override
Widget build(BuildContext context) {
return StreamBuilder<int>(
stream: RequestsService.instance.submittedCountStream(),
builder: (context, snapshot) {
final count = snapshot.data ?? 0;
return Stack(
alignment: Alignment.topRight,
children: [
IconButton(
icon: const Icon(Icons.receipt_long),
tooltip: 'Pedidos nuevos',
onPressed: onTap,
),
if (count > 0)
Positioned(
right: 6,
top: 6,
child: Container(
padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
decoration: BoxDecoration(
color: Colors.redAccent,
borderRadius: BorderRadius.circular(10),
),
constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
child: Text(
count > 99 ? '99+' : '$count',
style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
textAlign: TextAlign.center,
),
),
),
],
);
},
);
}
}