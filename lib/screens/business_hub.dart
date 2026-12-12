import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import '../data/local_database.dart';
import '../data/merchant_repository.dart';

class BusinessHubPage extends StatefulWidget {
  const BusinessHubPage({super.key});
  @override
  State<BusinessHubPage> createState() => _BusinessHubPageState();
}

class _BusinessHubPageState extends State<BusinessHubPage> {
  final repo = MerchantRepository.instance;
  final money = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
  List<Map<String, Object?>> products = [];
  List<Map<String, Object?>> customers = [];
  Map<String, int> totals = {};
  int pending = 0;
  bool loading = true;

  @override
  void initState() { super.initState(); load(); }

  Future<void> load() async {
    final db = await LocalDatabase.instance.database;
    final p = await db.query('products', where: 'is_active=1', orderBy: 'name COLLATE NOCASE');
    final c = await db.query('customers', orderBy: 'name COLLATE NOCASE');
    final s = await repo.summary(DateTime.now().subtract(const Duration(days: 1)), DateTime.now().add(const Duration(days: 1)));
    final q = await repo.pendingSyncCount();
    if (!mounted) return;
    setState(() { products=p; customers=c; totals=s; pending=q; loading=false; });
  }

  int paise(String value) {
    final n = double.tryParse(value.trim());
    if (n == null || !n.isFinite || n < 0) throw const FormatException('Enter a valid amount.');
    return (n * 100).round();
  }

  Future<void> addProduct() async {
    final name=TextEditingController(), price=TextEditingController(), stock=TextEditingController(text:'0'), threshold=TextEditingController(text:'5');
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title: const Text('Add product'),
      content: SingleChildScrollView(child: Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:name,decoration:const InputDecoration(labelText:'Product name')),
        TextField(controller:price,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Selling price (₹)')),
        TextField(controller:stock,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Opening stock')),
        TextField(controller:threshold,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Low-stock alert at')),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))],
    ));
    if(ok==true) {
      try { await repo.addProduct(name:name.text,sellingPricePaise:paise(price.text),openingStock:int.parse(stock.text),lowStockThreshold:int.parse(threshold.text)); }
      catch(e) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString()))); }
      await load();
    }
    name.dispose(); price.dispose(); stock.dispose(); threshold.dispose();
  }

  Future<void> adjust(Map<String,Object?> product) async {
    final qty=TextEditingController(), note=TextEditingController();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text('Adjust stock · '+(product['name'] as String)),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        Text('Current stock: '+product['stock_quantity'].toString()),
        TextField(controller:qty,keyboardType:const TextInputType.numberWithOptions(signed:true),decoration:const InputDecoration(labelText:'Quantity change (+5 or -2)')),
        TextField(controller:note,decoration:const InputDecoration(labelText:'Reason')),
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Update'))],
    ));
    if(ok==true) {
      try { await repo.adjustStock(productId:product['id'] as int,delta:int.parse(qty.text),note:note.text); }
      catch(e) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString()))); }
      await load();
    }
    qty.dispose(); note.dispose();
  }

  Future<void> checkout(Map<String,Object?> product) async {
    final qty=TextEditingController(text:'1');
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text('Quick cash sale · '+(product['name'] as String)),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        Text('Price: '+money.format((product['selling_price_paise'] as int)/100)),
        Text('Available: '+product['stock_quantity'].toString()),
        TextField(controller:qty,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Quantity')),
        const Text('This quick checkout records a fully-paid cash sale. Customer-credit billing is supported by the transaction layer and will be exposed in the full billing screen.'),
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Complete sale'))],
    ));
    if(ok==true) {
      try {
        final q=int.parse(qty.text);
        final price=product['selling_price_paise'] as int;
        await repo.createSale(items:[{'product_id':product['id'] as int,'quantity':q}],paidPaise:price*q);
        if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Sale saved offline. Stock updated.')));
      } catch(e) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString()))); }
      await load();
    }
    qty.dispose();
  }

  Future<void> reminder() async {
    if(customers.isEmpty) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Add a customer first.'))); return; }
    int selected=customers.first['id'] as int;
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setD)=>AlertDialog(
      title:const Text('Payment reminder'),
      content:DropdownButtonFormField<int>(
        value:selected, isExpanded:true,
        items:customers.map((c)=>DropdownMenuItem(value:c['id'] as int,child:Text(c['name'] as String))).toList(),
        onChanged:(v){if(v!=null)setD(()=>selected=v);},
      ),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Create draft'))],
    )));
    if(ok==true) {
      try { final draft=await repo.reminderDraft(selected); await Share.share(draft,subject:'Dhukaan payment reminder'); }
      catch(e) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString()))); }
      await load();
    }
  }

  @override
  Widget build(BuildContext context) {
    if(loading) return const Center(child:CircularProgressIndicator());
    final low=products.where((p)=>(p['stock_quantity'] as int)<=(p['low_stock_threshold'] as int)).length;
    return RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(16),children:[
      Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('Business overview',style:TextStyle(fontSize:18,fontWeight:FontWeight.w800)),
        const SizedBox(height:12),
        Wrap(spacing:12,runSpacing:12,children:[
          _metric('Today sales',money.format((totals['sales_paise']??0)/100),Icons.point_of_sale),
          _metric('Cash received',money.format((totals['cash_received_paise']??0)/100),Icons.payments_outlined),
          _metric('Low stock','$low',Icons.warning_amber_rounded),
          _metric('Pending sync','$pending',Icons.sync),
        ]),
      ]))),
      const SizedBox(height:12),
      Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[
        const Text('Inventory',style:TextStyle(fontSize:19,fontWeight:FontWeight.w800)),
        FilledButton.icon(onPressed:addProduct,icon:const Icon(Icons.add),label:const Text('Add product')),
      ]),
      if(products.isEmpty) const Card(child:Padding(padding:EdgeInsets.all(20),child:Text('No products yet. Add your first product.'))),
      ...products.map((p) {
        final stock=p['stock_quantity'] as int, threshold=p['low_stock_threshold'] as int;
        return Card(child:ListTile(
          leading:CircleAvatar(child:Icon(stock<=threshold?Icons.warning_amber:Icons.inventory_2_outlined)),
          title:Text(p['name'] as String,style:const TextStyle(fontWeight:FontWeight.w700)),
          subtitle:Text(money.format((p['selling_price_paise'] as int)/100)+' · Stock: $stock '+(p['unit'] as String)+(stock<=threshold?' · LOW STOCK':'')),
          trailing:PopupMenuButton<String>(onSelected:(v){if(v=='sale')checkout(p);if(v=='stock')adjust(p);},itemBuilder:(_)=>const [
            PopupMenuItem(value:'sale',child:Text('Quick cash sale')),
            PopupMenuItem(value:'stock',child:Text('Adjust stock')),
          ]),
        ));
      }),
      const SizedBox(height:12),
      Card(child:ListTile(leading:const Icon(Icons.notifications_active_outlined),title:const Text('Create payment reminder'),subtitle:const Text('Generate and share an editable customer reminder'),trailing:const Icon(Icons.chevron_right),onTap:reminder)),
      Card(child:ListTile(leading:const Icon(Icons.history),title:const Text('Local activity history'),subtitle:const Text('Audit events are stored on this device and remain available offline.'),trailing:const Icon(Icons.chevron_right),onTap:()=>showDialog(context:context,builder:(ctx)=>const AlertDialog(title:Text('Activity history'),content:Text('Audit records are being captured in SQLite. A dedicated searchable activity screen is part of the next UI pass.'))))),
    ]));
  }

  Widget _metric(String label,String value,IconData icon)=>SizedBox(width:145,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Icon(icon,color:Theme.of(context).colorScheme.primary),const SizedBox(height:6),
    Text(value,style:const TextStyle(fontSize:17,fontWeight:FontWeight.w800)),Text(label,style:TextStyle(color:Theme.of(context).colorScheme.onSurfaceVariant)),
  ]));
}
