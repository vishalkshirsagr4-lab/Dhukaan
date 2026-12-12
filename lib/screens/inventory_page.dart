import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../data/local_database.dart';
import '../data/merchant_repository.dart';

class InventoryPage extends StatefulWidget {
  const InventoryPage({super.key});
  @override State<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends State<InventoryPage> {
  final _search = TextEditingController();
  List<Map<String, Object?>> _items = [];
  bool _loading = true, _lowOnly = false;
  final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
  @override void initState() { super.initState(); _search.addListener(_load); _load(); }
  @override void dispose() { _search.dispose(); super.dispose(); }
  Future<void> _load() async {
    final db = await LocalDatabase.instance.database;
    final q = '%' + _search.text.trim() + '%';
    final rows = await db.query('products', where: 'is_active=1 AND (name LIKE ? OR sku LIKE ?)', whereArgs: [q,q], orderBy: 'name COLLATE NOCASE');
    if (mounted) setState(() { _items = rows; _loading = false; });
  }
  void _msg(String s) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s))); }
  Future<void> _add() async {
    final name=TextEditingController(), sku=TextEditingController(), price=TextEditingController(), stock=TextEditingController(text:'0'), threshold=TextEditingController(text:'5');
    String unit='pcs';
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setD)=>AlertDialog(
      title: const Text('Add product'),
      content: SingleChildScrollView(child: SizedBox(width:400,child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:name,decoration:const InputDecoration(labelText:'Product name *')),
        const SizedBox(height:10), TextField(controller:sku,decoration:const InputDecoration(labelText:'SKU / code')),
        const SizedBox(height:10), TextField(controller:price,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Selling price',prefixText:'₹ ')),
        const SizedBox(height:10), TextField(controller:stock,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Opening stock')),
        const SizedBox(height:10), DropdownButtonFormField<String>(initialValue:unit,decoration:const InputDecoration(labelText:'Unit'),items:const ['pcs','kg','g','ltr','ml','box','pack'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v){if(v!=null)setD(()=>unit=v);}),
        const SizedBox(height:10), TextField(controller:threshold,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Low-stock threshold')),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))],
    )));
    if(ok==true){ final p=double.tryParse(price.text), s=double.tryParse(stock.text), t=double.tryParse(threshold.text);
      if(name.text.trim().isEmpty||p==null||!p.isFinite||p<0||s==null||!s.isFinite||s<0||t==null||!t.isFinite||t<0){_msg('Enter valid product details.');}
      else { try { await MerchantRepository.instance.addProduct(name:name.text.trim(),sku:sku.text.trim(),unit:unit,pricePaise:(p*100).round(),openingStock:s,lowStockThreshold:t); await _load(); _msg('Product saved offline.'); } catch(e){_msg('Could not save product: '+e.toString());} }
    }
    name.dispose();sku.dispose();price.dispose();stock.dispose();threshold.dispose();
  }
  Future<void> _adjust(Map<String,Object?> p) async {
    final qty=TextEditingController(), reason=TextEditingController(); bool add=true;
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setD)=>AlertDialog(
      title:Text('Adjust '+(p['name'] as String)),
      content:Column(mainAxisSize:MainAxisSize.min,children:[Text('Current stock: '+p['stock_qty'].toString()+' '+(p['unit'] as String)),const SizedBox(height:12),
        SegmentedButton<bool>(segments:const [ButtonSegment(value:true,label:Text('Add'),icon:Icon(Icons.add)),ButtonSegment(value:false,label:Text('Remove'),icon:Icon(Icons.remove))],selected:{add},onSelectionChanged:(v)=>setD(()=>add=v.first)),
        const SizedBox(height:12),TextField(controller:qty,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Quantity')),
        const SizedBox(height:12),TextField(controller:reason,decoration:const InputDecoration(labelText:'Reason *')),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))],
    )));
    if(ok==true){final n=double.tryParse(qty.text);if(n==null||!n.isFinite||n<=0||reason.text.trim().isEmpty){_msg('Enter a valid quantity and reason.');}else{try{await MerchantRepository.instance.adjustStock(productId:p['id'] as int,change:add?n:-n,reason:reason.text.trim());await _load();_msg('Stock updated.');}catch(e){_msg(e.toString().replaceFirst('Bad state: ',''));}}}
    qty.dispose();reason.dispose();
  }
  @override Widget build(BuildContext context) {
    final low=_items.where((p)=>(p['stock_qty'] as num)<=(p['low_stock_threshold'] as num)).length;
    final shown=_lowOnly?_items.where((p)=>(p['stock_qty'] as num)<=(p['low_stock_threshold'] as num)).toList():_items;
    return Scaffold(body:Column(children:[
      Padding(padding:const EdgeInsets.all(16),child:TextField(controller:_search,decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search products or SKU'))),
      Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:Row(children:[Expanded(child:Text(_items.length.toString()+' products')),if(low>0)TextButton.icon(onPressed:()=>setState(()=>_lowOnly=!_lowOnly),icon:const Icon(Icons.warning_amber),label:Text(_lowOnly?'Show all':low.toString()+' low stock'))])),
      Expanded(child:_loading?const Center(child:CircularProgressIndicator()):shown.isEmpty?Center(child:Text(_lowOnly?'No low-stock products.':'No products yet. Add your first product.')):ListView.separated(padding:const EdgeInsets.fromLTRB(16,8,16,88),itemCount:shown.length,separatorBuilder:(_,__)=>const SizedBox(height:6),itemBuilder:(ctx,i){
        final p=shown[i], isLow=(p['stock_qty'] as num)<=(p['low_stock_threshold'] as num);
        return Card(child:ListTile(leading:CircleAvatar(child:Icon(Icons.inventory_2_outlined,color:isLow?Colors.deepOrange:const Color(0xFF146B55))),title:Text(p['name'] as String,style:const TextStyle(fontWeight:FontWeight.w700)),subtitle:Text(_money.format((p['price_paise'] as int)/100)+' • '+(p['sku'] as String)+'\nStock: '+p['stock_qty'].toString()+' '+(p['unit'] as String)),isThreeLine:true,trailing:IconButton(tooltip:'Adjust stock',onPressed:()=>_adjust(p),icon:const Icon(Icons.tune))));
      })),
    ]),floatingActionButton:FloatingActionButton.extended(onPressed:_add,icon:const Icon(Icons.add),label:const Text('Add product')));
  }
}