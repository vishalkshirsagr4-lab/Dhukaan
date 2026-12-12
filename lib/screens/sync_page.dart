import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/local_database.dart';
import '../data/sync_service.dart';

class SyncPage extends StatefulWidget {
  const SyncPage({super.key});
  @override State<SyncPage> createState() => _SyncPageState();
}
class _SyncPageState extends State<SyncPage> {
  final endpoint=TextEditingController(), email=TextEditingController(), password=TextEditingController();
  bool loading=true,running=false,register=true,authenticated=false;
  List<Map<String,Object?>> pending=[],conflicts=[];
  String? configured;
  @override void initState(){super.initState();refresh();}
  @override void dispose(){endpoint.dispose();email.dispose();password.dispose();super.dispose();}
  Future<void> refresh() async {
    final db=await LocalDatabase.instance.database;
    final saved=await SyncService.instance.endpoint();
    final p=await db.query('sync_queue',where:"status!='synced'",orderBy:'created_at DESC',limit:100);
    final c=await db.query('sync_conflicts',where:"resolution='pending'",orderBy:'created_at DESC',limit:100);
    final auth=await SyncService.instance.isAuthenticated;
    if(!mounted)return;
    setState((){configured=saved;endpoint.text=saved??'';pending=p;conflicts=c;authenticated=auth;loading=false;});
  }
  void message(String value){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(value)));}
  Future<void> saveEndpoint() async {try{await SyncService.instance.saveEndpoint(endpoint.text);await refresh();message('Server URL saved.');}catch(e){message(e.toString());}}
  Future<void> authAction() async {
    try {
      await SyncService.instance.saveEndpoint(endpoint.text);
      await SyncService.instance.authenticate(baseUrl:endpoint.text,email:email.text,password:password.text,register:register);
      password.clear();await refresh();message(register?'Merchant account created and signed in.':'Signed in successfully.');
    }catch(e){message(e.toString().replaceFirst('Bad state: ',''));}
  }
  Future<void> signOut() async {await SyncService.instance.signOut();await refresh();message('Signed out on this device.');}
  Future<void> runSync() async {
    setState(()=>running=true);
    try{final r=await SyncService.instance.syncNow();message('Sent ${r.sent}; synced ${r.synced}; conflicts ${r.conflicts}; not acknowledged ${r.failed}.');}
    catch(e){message(e.toString().replaceFirst('Bad state: ',''));}
    finally{if(mounted){setState(()=>running=false);await refresh();}}
  }
  Future<void> inspectConflict(Map<String,Object?> c) async {
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Conflict details'),
      content:SizedBox(width:480,child:SingleChildScrollView(child:SelectableText('LOCAL\n${c['local_json']}\n\nREMOTE\n${c['remote_json']}'))),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close')),
        TextButton(onPressed:()async{await Clipboard.setData(ClipboardData(text:'LOCAL\n${c['local_json']}\nREMOTE\n${c['remote_json']}'));if(ctx.mounted)Navigator.pop(ctx);message('Copied.');},child:const Text('Copy')),
        FilledButton(onPressed:()async{try{await SyncService.instance.keepLocalAndRetry(c['id'] as int);if(ctx.mounted)Navigator.pop(ctx);await refresh();}catch(e){message(e.toString());}},child:const Text('Keep local & retry'))
      ],
    ));
  }
  @override Widget build(BuildContext context){
    if(loading)return const Center(child:CircularProgressIndicator());
    return Scaffold(body:RefreshIndicator(onRefresh:refresh,child:ListView(padding:const EdgeInsets.all(16),children:[
      Text('Cloud synchronization',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w800)),
      const SizedBox(height:6),
      const Text('Your records are saved locally first. Connect to your Cloudflare Worker to create an account and sync queued changes.'),
      const SizedBox(height:14),
      Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('Cloudflare Worker URL',style:TextStyle(fontWeight:FontWeight.bold)),
        const SizedBox(height:8),
        TextField(controller:endpoint,keyboardType:TextInputType.url,decoration:const InputDecoration(hintText:'https://dhukaan-api.your-subdomain.workers.dev')),
        const SizedBox(height:8),
        OutlinedButton(onPressed:saveEndpoint,child:const Text('Save server URL')),
      ]))),
      Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[const Expanded(child:Text('Merchant authentication',style:TextStyle(fontWeight:FontWeight.bold))),if(authenticated)const Chip(label:Text('Signed in'))]),
        if(!authenticated)...[
          const SizedBox(height:8),
          TextField(controller:email,keyboardType:TextInputType.emailAddress,autocorrect:false,decoration:const InputDecoration(labelText:'Email')),
          const SizedBox(height:8),
          TextField(controller:password,obscureText:true,decoration:const InputDecoration(labelText:'Password (minimum 10 characters)')),
          const SizedBox(height:8),
          Row(children:[
            Expanded(child:OutlinedButton(onPressed:()=>setState(()=>register=!register),child:Text(register?'Have an account? Sign in':'Need an account? Register'))),
            const SizedBox(width:8),
            Expanded(child:FilledButton(onPressed:authAction,child:Text(register?'Create account':'Sign in'))),
          ]),
        ] else Row(children:[const Expanded(child:Text('Your session token is stored in Android secure storage.')),TextButton(onPressed:signOut,child:const Text('Sign out'))]),
      ]))),
      const SizedBox(height:10),
      FilledButton.icon(onPressed:running||!authenticated||configured==null?null:runSync,icon:running?const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.sync),label:Text(running?'Syncing…':'Sync now')),
      const SizedBox(height:16),
      Row(children:[Expanded(child:Text('Pending operations (${pending.length})',style:const TextStyle(fontWeight:FontWeight.bold,fontSize:17))),TextButton(onPressed:refresh,child:const Text('Refresh'))]),
      if(pending.isEmpty)const Card(child:ListTile(leading:Icon(Icons.check_circle_outline,color:Colors.green),title:Text('No pending operations')))
      else ...pending.map((r)=>Card(child:ListTile(leading:const Icon(Icons.cloud_upload_outlined),title:Text('${r['entity_type']} • ${r['operation']}'),subtitle:Text('Status: ${r['status']} • Attempts: ${r['attempts']}\n${r['last_error']??r['operation_id']}'),isThreeLine:true))),
      const SizedBox(height:16),
      Text('Unresolved conflicts (${conflicts.length})',style:const TextStyle(fontWeight:FontWeight.bold,fontSize:17)),
      if(conflicts.isEmpty)const Card(child:ListTile(leading:Icon(Icons.verified_outlined),title:Text('No unresolved conflicts')))
      else ...conflicts.map((c)=>Card(child:ListTile(leading:const Icon(Icons.warning_amber,color:Colors.deepOrange),title:Text('${c['entity_type']} • ${c['entity_id']}'),subtitle:Text('Operation: ${c['operation_id']}'),onTap:()=>inspectConflict(c)))),
      const SizedBox(height:12),
      const Text('Current backend milestone: authenticated, merchant-scoped, idempotent mutation inbox. Cloud-side customer/stock/bill materialization and downloading changes to another device are not implemented yet.',style:TextStyle(color:Colors.grey)),
    ])));
  }
}
