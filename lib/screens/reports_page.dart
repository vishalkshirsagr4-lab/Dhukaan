import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../data/merchant_repository.dart';

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});
  @override State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  DateTime _day=DateTime.now();
  Map<String,int> _summary={'sales':0,'cash':0};
  Map<String,int> _monthly={'sales':0,'cash':0};
  List<Map<String,Object?>> _low=[];
  bool _loading=true;
  final _money=NumberFormat.currency(locale:'en_IN',symbol:'₹',decimalDigits:2);
  @override void initState(){super.initState();_load();}
  Future<void> _load() async {
    setState(()=>_loading=true);
    final repo=MerchantRepository.instance;
    final results=await Future.wait([repo.dailySummary(_day),repo.lowStockProducts(),repo.monthlySummary(_day)]);
    if(!mounted)return;
    setState(() {
      _summary = results[0] as Map<String, int>;
      _low = results[1] as List<Map<String, Object?>>;
      _monthly = results[2] as Map<String, int>;
      _loading = false;
    });
  }
  Future<void> _pickDay() async {
    final picked=await showDatePicker(context:context,initialDate:_day,firstDate:DateTime(2020),lastDate:DateTime.now());
    if(picked!=null){setState(()=>_day=picked);await _load();}
  }
  @override Widget build(BuildContext context){
    final date=DateFormat('EEEE, d MMM yyyy').format(_day);
    return RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(16),children:[
      Row(children:[Expanded(child:Text('Business overview',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w800))),IconButton(onPressed:_pickDay,tooltip:'Choose date',icon:const Icon(Icons.calendar_month))]),
      Text(date,style:TextStyle(color:Colors.grey.shade700)),
      const SizedBox(height:16),
      if(_loading) const LinearProgressIndicator() else Wrap(spacing:12,runSpacing:12,children:[
        _metric('Total sales',_money.format((_summary['sales']??0)/100),Icons.point_of_sale),
        _metric('Cash received',_money.format((_summary['cash']??0)/100),Icons.payments_outlined),
        _metric('Credit given',_money.format(((_summary['sales']??0)-(_summary['cash']??0))/100),Icons.account_balance_wallet_outlined),
      ]),
      const SizedBox(height:16),
      Text(DateFormat('MMMM yyyy').format(_day)+' • Monthly totals',style:const TextStyle(fontWeight:FontWeight.w800,fontSize:17)),
      const SizedBox(height:8),
      if(!_loading) Wrap(spacing:12,runSpacing:12,children:[
        _metric('Monthly sales',_money.format((_monthly['sales']??0)/100),Icons.calendar_month),
        _metric('Monthly cash',_money.format((_monthly['cash']??0)/100),Icons.account_balance_wallet),
      ]),
      const SizedBox(height:24),
      Row(children:[const Expanded(child:Text('Low-stock alerts',style:TextStyle(fontSize:18,fontWeight:FontWeight.w800))),Text(_low.length.toString()+' items',style:TextStyle(color:Colors.grey.shade700))]),
      const SizedBox(height:8),
      if(_low.isEmpty) const Card(child:Padding(padding:EdgeInsets.all(16),child:Row(children:[Icon(Icons.check_circle_outline,color:Colors.green),SizedBox(width:10),Expanded(child:Text('All active products are above their alert threshold.'))])))
      else ..._low.map((p)=>Card(child:ListTile(leading:const Icon(Icons.warning_amber_rounded,color:Colors.deepOrange),title:Text(p['name'] as String,style:const TextStyle(fontWeight:FontWeight.w700)),subtitle:Text('Current: '+p['stock_qty'].toString()+' '+(p['unit'] as String)+' • Alert at '+p['low_stock_threshold'].toString()),dense:true))),
      const SizedBox(height:18),
      const Card(child:Padding(padding:EdgeInsets.all(16),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(Icons.info_outline),SizedBox(width:12),Expanded(child:Text('Reports are calculated from bills saved on this device. Daily figures use the selected calendar date.'))]))),
    ]));
  }
  Widget _metric(String title,String value,IconData icon)=>SizedBox(width:MediaQuery.sizeOf(context).width>700?220:(MediaQuery.sizeOf(context).width-44)/2,child:Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(icon,color:const Color(0xFF146B55)),const SizedBox(height:12),Text(value,style:const TextStyle(fontSize:20,fontWeight:FontWeight.w800)),Text(title,style:TextStyle(color:Colors.grey.shade700))]))));
}