import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../data/local_database.dart';
import '../data/merchant_repository.dart';

class BillingPage extends StatefulWidget {
  const BillingPage({super.key});
  @override State<BillingPage> createState() => _BillingPageState();
}
class _BillDraft { _BillDraft(this.productId,this.quantity); int productId; final TextEditingController quantity; }
class _BillingPageState extends State<BillingPage> {
  List<Map<String,Object?>> products=[]; List<Map<String,Object?>> customers=[];
  final List<_BillDraft> lines=[]; final paid=TextEditingController(text:'0'); final note=TextEditingController();
  int? customerId; bool loading=true,saving=false;
  final money=NumberFormat.currency(locale:'en_IN',symbol:'₹',decimalDigits:2);
  @override void initState(){super.initState();load();}
  @override void dispose(){for(final l in lines){l.quantity.dispose();}paid.dispose();note.dispose();super.dispose();}
  Future<void> load() async {final db=await LocalDatabase.instance.database;final r=await Future.wait([db.query('products',where:'is_active=1 AND stock_qty>0',orderBy:'name COLLATE NOCASE'),db.query('customers',orderBy:'name COLLATE NOCASE')]);if(!mounted)return;setState((){products=r[0];customers=r[1];customerId=customers.isEmpty?null:customers.first['id'] as int;loading=false;});}
  Map<String,Object?>? product(int id){for(final p in products){if(p['id']==id)return p;}return null;}
  int get total => calculateBillSubtotalPaise(
    lines.map((line) => BillLine(
      productId: line.productId,
      quantity: double.tryParse(line.quantity.text.trim()) ?? 0,
    )).where((line) => line.quantity.isFinite && line.quantity > 0),
    {for (final item in products) item['id'] as int: item['price_paise'] as int},
  );
  void msg(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}
  void addLine(){if(products.isEmpty){msg('Add products with stock first.');return;}setState(()=>lines.add(_BillDraft(products.first['id'] as int,TextEditingController(text:'1'))));}
  Future<void> saveBill() async {
    if(lines.isEmpty){msg('Add at least one product.');return;}
    final p=double.tryParse(paid.text.trim());if(p==null||!p.isFinite||p<0){msg('Enter a valid payment.');return;}
    final paidPaise=(p*100).round();if(paidPaise>total){msg('Payment cannot exceed bill total.');return;}
    final parsed=<BillLine>[];for(final l in lines){final q=double.tryParse(l.quantity.text.trim());if(q==null||!q.isFinite||q<=0){msg('Enter a valid quantity for every item.');return;}parsed.add(BillLine(productId:l.productId,quantity:q));}
    if(paidPaise<total&&customerId==null){msg('Select a customer for unpaid credit.');return;}
    setState(()=>saving=true);try{await MerchantRepository.instance.createBill(lines:parsed,customerId:customerId,paidPaise:paidPaise,note:note.text.trim());if(!mounted)return;for(final l in lines){l.quantity.dispose();}setState(()=>lines.clear());paid.text='0';note.clear();await load();msg('Bill saved offline. Stock and Khata updated.');}catch(e){msg(e.toString().replaceFirst('Bad state: ',''));}finally{if(mounted)setState(()=>saving=false);}
  }
  @override Widget build(BuildContext context){final amount=total;return Scaffold(body:loading?const Center(child:CircularProgressIndicator()):products.isEmpty?const Center(child:Text('No products with available stock. Add products in Inventory first.')):ListView(padding:const EdgeInsets.all(16),children:[
    Row(children:[Expanded(child:Text('New bill',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w800))),Text('Offline ready',style:TextStyle(color:Colors.green.shade700))]),const SizedBox(height:12),
    Card(child:Padding(padding:const EdgeInsets.all(12),child:DropdownButtonFormField<int?>(value:customerId,decoration:const InputDecoration(labelText:'Customer'),items:[const DropdownMenuItem<int?>(value:null,child:Text('Walk-in customer')),...customers.map((c)=>DropdownMenuItem<int?>(value:c['id'] as int,child:Text(c['name'] as String)))],onChanged:(v)=>setState(()=>customerId=v)))),
    Row(children:[const Expanded(child:Text('Items',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold))),TextButton.icon(onPressed:addLine,icon:const Icon(Icons.add),label:const Text('Add item'))]),
    if(lines.isEmpty)const Card(child:Padding(padding:EdgeInsets.all(16),child:Text('Add products to this bill.'))),
    ...lines.asMap().entries.map((e){final l=e.value;final p=product(l.productId);final q=double.tryParse(l.quantity.text)??0;final lineTotal=p==null?0:((p['price_paise'] as int)*q).round();return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[Row(children:[Expanded(child:DropdownButtonFormField<int>(value:l.productId,decoration:const InputDecoration(labelText:'Product'),items:products.map((p)=>DropdownMenuItem(value:p['id'] as int,child:Text(p['name'] as String,overflow:TextOverflow.ellipsis))).toList(),onChanged:(v){if(v!=null)setState(()=>l.productId=v);})),IconButton(onPressed:()=>setState(()=>lines.removeAt(e.key).quantity.dispose()),icon:const Icon(Icons.delete_outline))]),Row(children:[Expanded(child:TextField(controller:l.quantity,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:'Quantity',helperText:'Available: '+(p?['stock_qty']?.toString()??'0')+' '+(p?['unit']?.toString()??'')),onChanged:(_)=>setState((){}))),const SizedBox(width:12),Text(money.format(lineTotal/100),style:const TextStyle(fontWeight:FontWeight.bold))])])));}),
    Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(children:[Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[const Text('Bill total'),Text(money.format(amount/100),style:const TextStyle(fontSize:22,fontWeight:FontWeight.w900))]),const SizedBox(height:12),TextField(controller:paid,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Amount received',prefixText:'₹ '),onChanged:(_)=>setState((){})),const SizedBox(height:12),TextField(controller:note,decoration:const InputDecoration(labelText:'Note (optional)')),const SizedBox(height:12),Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[const Text('Balance due'),Text(money.format((amount-((double.tryParse(paid.text)??0)*100).round()).clamp(0,amount)/100),style:const TextStyle(fontWeight:FontWeight.bold,color:Colors.deepOrange))])]))),
    const SizedBox(height:12),FilledButton.icon(onPressed:saving?null:saveBill,icon:saving?const SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.receipt_long),label:Text(saving?'Saving…':'Save bill offline')),
    const SizedBox(height:10),const Text('Stock deduction and unpaid Khata credit are saved with the bill in one SQLite transaction.',textAlign:TextAlign.center,style:TextStyle(color:Colors.grey))
  ]));}
}
