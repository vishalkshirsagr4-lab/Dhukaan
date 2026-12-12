import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/local_database.dart';
import '../data/sync_service.dart';

class SyncPage extends StatefulWidget {const SyncPage({super.key});@override State<SyncPage> createState()=>_SyncPageState();}
class _SyncPageState extends State<SyncPage>{final endpoint=TextEditingController();bool loading=true,running=false;List<Map<String,Object?>> pending=[],conflicts=[];String? configured;
 @override void initState(){super.initState();refresh();}
 @override void dispose(){endpoint.dispose();super.dispose();}
 Future<void> refresh() async {final db=await LocalDatabase.instance.database;final e=await SyncService.instance.endpoint();final p=await db.query('sync_queue',where:"status!='synced'",orderBy:'created_at DESC',limit:100);final c=await db.query('sync_conflicts',where:"resolution='pending'",orderBy:'created_at DESC',limit:100);if(mounted)setState((){configured=e;endpoint.text=e??'';pending=p;conflicts=c;loading=false;});}
 void msg(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}
 Future<void> save() async {try{await SyncService.instance.saveEndpoint(endpoint.text);await refresh();msg('Sync endpoint saved.');}catch(e){msg(e.toString());}}
 Future<void> runSync() async {setState(()=>running=true);try{final r=await SyncService.instance.syncNow();msg('Sent ${r.sent}; synced ${r.synced}; conflicts ${r.conflicts}; not acknowledged ${r.failed}.');}catch(e){msg(e.toString().replaceFirst('Bad state: ',''));}finally{if(mounted){setState(()=>running=false);await refresh();}}}
 @override Widget build(BuildContext context)=>Scaffold(body:loading?const Center(child:CircularProgressIndicator()):RefreshIndicator(onRefresh:refresh,child:ListView(padding:const EdgeInsets.all(16),children:[
  Text('Cloud synchronization',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w800)),const SizedBox(height:8),const Text('Local changes remain saved even without internet. Configure a compatible server endpoint before syncing.'),const SizedBox(height:16),
  Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Server URL',style:TextStyle(fontWeight:FontWeight.bold)),const SizedBox(height:8),TextField(controller:endpoint,keyboardType:TextInputType.url,decoration:const InputDecoration(hintText:'https://your-api.example.com')),const SizedBox(height:10),Row(children:[Expanded(child:OutlinedButton(onPressed:save,child:const Text('Save endpoint'))),const SizedBox(width:10),Expanded(child:FilledButton.icon(onPressed:running||configured==null?null:runSync,icon:running?const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.sync),label:Text(running?'Syncing…':'Sync now')))])]))),
  const SizedBox(height:16),Row(children:[Expanded(child:Text('Pending operations (${pending.length})',style:const TextStyle(fontWeight:FontWeight.bold,fontSize:17))),TextButton(onPressed:refresh,child:const Text('Refresh'))]),
  if(pending.isEmpty)const Card(child:ListTile(leading:Icon(Icons.check_circle_outline,color:Colors.green),title:Text('No pending operations')))
  else ...pending.map((r)=>Card(child:ListTile(leading:const Icon(Icons.cloud_upload_outlined),title:Text((r['entity_type'] as String)+' • '+(r['operation'] as String)),subtitle:Text('Status: ${r['status']} • Attempts: ${r['attempts']}\n${r['last_error']??r['operation_id']}'),isThreeLine:true))),
  const SizedBox(height:16),Text('Unresolved conflicts (${conflicts.length})',style:const TextStyle(fontWeight:FontWeight.bold,fontSize:17)),
  if(conflicts.isEmpty)const Card(child:ListTile(leading:Icon(Icons.verified_outlined),title:Text('No unresolved conflicts')))
  else ...conflicts.map((c)=>Card(child:ListTile(leading:const Icon(Icons.warning_amber,color:Colors.deepOrange),title:Text((c['entity_type'] as String)+' • '+(c['entity_id'] as String)),subtitle:Text('Operation: ${c['operation_id']}'),onTap:()=>showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Conflict details'),content:SingleChildScrollView(child:Text('LOCAL\n${c['local_json']}\n\nREMOTE\n${c['remote_json']}')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close')),TextButton(onPressed:()async{await Clipboard.setData(ClipboardData(text:'LOCAL\n${c['local_json']}\nREMOTE\n${c['remote_json']}'));if(ctx.mounted)Navigator.pop(ctx);},child:const Text('Copy details'))])))),
  const SizedBox(height:12),const Text('Server contract: POST /sync/batch with operation_id on every mutation. The server must enforce a unique operation_id constraint and return accepted operation IDs or conflict records. A client alone cannot guarantee server-side duplicate prevention.',style:TextStyle(color:Colors.grey)),
 ])));
}
