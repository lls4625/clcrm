import 'package:flutter/material.dart';

import '../core/countries.dart';
import '../core/models.dart';

class CustomerCountryBadge extends StatelessWidget {
  const CustomerCountryBadge({super.key,required this.code});
  final String code;
  @override
  Widget build(BuildContext context) => Semantics(label:'客户所在国家/地区：${countryLabel(code)}',
    child:ExcludeSemantics(child:Container(
      padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),
      decoration:BoxDecoration(color:Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius:BorderRadius.circular(8)),
      child:Text(countryLabel(code),style:Theme.of(context).textTheme.labelMedium))));
}

class CustomerIdentity extends StatelessWidget {
  const CustomerIdentity({super.key,required this.customer,this.nameStyle});
  final CrmRecord customer;
  final TextStyle? nameStyle;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(customer.text('name'),style:nameStyle),
    const SizedBox(height:4),
    CustomerCountryBadge(code:customer.text('country_code')),
  ]);
}
