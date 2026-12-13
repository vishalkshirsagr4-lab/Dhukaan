import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../data/merchant_repository.dart';

class ReportsPage extends StatefulWidget {
  const ReportsPage({
    super.key,
    this.dailySummaryLoader,
    this.lowStockProductsLoader,
    this.monthlySummaryLoader,
  });

  final Future<Map<String, int>> Function(DateTime)? dailySummaryLoader;
  final Future<List<Map<String, Object?>>> Function()? lowStockProductsLoader;
  final Future<Map<String, int>> Function(DateTime)? monthlySummaryLoader;

  @override State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  DateTime _day=DateTime.now();
  Map<String,int> _summary={'sales':0,'cash':0,'credit':0};
  Map<String,int> _monthly={'sales':0,'cash':0,'credit':0};
  List<Map<String,Object?>> _low=[];
  bool _loading=true;
  bool _hasLoaded=false;
  String? _error;
  final _money=NumberFormat.currency(locale:'en_IN',symbol:'₹',decimalDigits:2);
  @override void initState(){super.initState();_load();}
  Future<void> _load() async {
    if (!mounted) return;
    setState(()=>_loading=true);
    final repo=MerchantRepository.instance;
    try {
      final results=await Future.wait([
        widget.dailySummaryLoader?.call(_day) ?? repo.dailySummary(_day),
        widget.lowStockProductsLoader?.call() ?? repo.lowStockProducts(),
        widget.monthlySummaryLoader?.call(_day) ?? repo.monthlySummary(_day),
      ]);
      if(!mounted)return;
      setState(() {
        _summary = results[0] as Map<String, int>;
        _low = results[1] as List<Map<String, Object?>>;
        _monthly = results[2] as Map<String, int>;
        _hasLoaded = true;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if(!mounted)return;
      setState(() {
        _error = 'Could not load report data. $error';
        _loading = false;
      });
    }
  }
  Future<void> _pickDay() async {
    final picked=await showDatePicker(context:context,initialDate:_day,firstDate:DateTime(2020),lastDate:DateTime.now());
    if(picked!=null){setState(()=>_day=picked);await _load();}
  }
  @override Widget build(BuildContext context){
    final date=DateFormat('EEEE, d MMM yyyy').format(_day);
    final month=DateFormat('MMMM yyyy').format(_day);
    return RefreshIndicator(onRefresh:_load,child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(16),children:[
      Row(children:[Expanded(child:Text('Business overview',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w800))),IconButton(onPressed:_pickDay,tooltip:'Choose date',icon:const Icon(Icons.calendar_month))]),
      Text(date,style:TextStyle(color:Colors.grey.shade700)),
      const SizedBox(height:16),
      if(_loading && !_hasLoaded) const LinearProgressIndicator(),
      if(_error!=null) Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(_error!),
        const SizedBox(height:8),
        Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:_loading?null:_load,icon:const Icon(Icons.refresh),label:const Text('Retry'))),
      ]))),
      if(_hasLoaded) Wrap(spacing:12,runSpacing:12,children:[
        _metric('Total sales',_money.format((_summary['sales']??0)/100),Icons.point_of_sale),
        _metric('Payments received',_money.format((_summary['cash']??0)/100),Icons.payments_outlined),
        _metric('Credit given',_money.format((_summary['credit']??0)/100),Icons.account_balance_wallet_outlined),
      ]),
      const SizedBox(height:16),
      if(_hasLoaded) ...[
        Text('$month • Monthly totals',style:const TextStyle(fontWeight:FontWeight.w800,fontSize:17)),
        const SizedBox(height:8),
        Wrap(spacing:12,runSpacing:12,children:[
          _metric('Monthly sales',_money.format((_monthly['sales']??0)/100),Icons.calendar_month),
          _metric('Monthly payments',_money.format((_monthly['cash']??0)/100),Icons.account_balance_wallet),
          _metric('Monthly credit',_money.format((_monthly['credit']??0)/100),Icons.account_balance_wallet_outlined),
        ]),
        const SizedBox(height:24),
        Row(children:[const Expanded(child:Text('Low-stock alerts',style:TextStyle(fontSize:18,fontWeight:FontWeight.w800))),Text('${_low.length} items',style:TextStyle(color:Colors.grey.shade700))]),
        const SizedBox(height:8),
        if(_low.isEmpty) const Card(child:Padding(padding:EdgeInsets.all(16),child:Row(children:[Icon(Icons.check_circle_outline,color:Colors.green),SizedBox(width:10),Expanded(child:Text('All active products are above their alert threshold.'))])))
        else ..._low.map((p)=>Card(child:ListTile(leading:const Icon(Icons.warning_amber_rounded,color:Colors.deepOrange),title:Text(p['name'] as String,style:const TextStyle(fontWeight:FontWeight.w700)),subtitle:Text('Current: ${p['stock_qty']} ${p['unit']} • Alert at ${p['low_stock_threshold']}'),dense:true))),
      ],
      const SizedBox(height:18),
      const Card(child:Padding(padding:EdgeInsets.all(16),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(Icons.info_outline),SizedBox(width:12),Expanded(child:Text('Reports use bills and Khata entries saved on this device. Daily figures use the selected calendar date.'))]))),
    ]));
  }
  Widget _metric(String title,String value,IconData icon)=>SizedBox(width:MediaQuery.sizeOf(context).width>700?220:(MediaQuery.sizeOf(context).width-44)/2,child:Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(icon,color:const Color(0xFF146B55)),const SizedBox(height:12),Text(value,style:const TextStyle(fontSize:20,fontWeight:FontWeight.w800)),Text(title,style:TextStyle(color:Colors.grey.shade700))]))));
}