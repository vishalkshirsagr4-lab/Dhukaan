import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../data/local_database.dart';

class AuditPage extends StatefulWidget { const AuditPage({super.key}); @override State<AuditPage> createState()=>_AuditPageState(); }
class _AuditPageState extends State<AuditPage>{
 List<Map<String,Object?>> rows=[];bool loading=true;
 @override void initState(){super.initState();load();}
 Future<void> load() async {final db=await LocalDatabase.instance.database;final r=await db.query('audit_log',orderBy:'created_at DESC',limit:300);if(mounted)setState(() { rows=r; loading=false; });}
 @override Widget build(BuildContext context)=>Scaffold(body:loading?const Center(child:CircularProgressIndicator()):RefreshIndicator(onRefresh:load,child:rows.isEmpty?const Center(child:Text('No activity recorded yet.')):ListView.separated(padding:const EdgeInsets.all(16),itemCount:rows.length,separatorBuilder:(_,__)=>const SizedBox(height:6),itemBuilder:(ctx,i){final r=rows[i];final d=DateTime.tryParse(r['created_at'] as String);return Card(child:ListTile(leading:const CircleAvatar(child:Icon(Icons.history)),title:Text((r['entity_type'] as String)+' • '+(r['action'] as String),style:const TextStyle(fontWeight:FontWeight.w700)),subtitle:Text((r['details'] as String)+'\n'+(d==null?'':DateFormat('dd MMM yyyy, hh:mm a').format(d))),isThreeLine:true,trailing:Text('#'+r['entity_id'].toString())));}));
}
