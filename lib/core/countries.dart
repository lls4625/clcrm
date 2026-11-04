import 'models.dart';

class CountryProfile {
  const CountryProfile(this.code, this.name, this.labels, this.currency,
      {this.postal = true});
  final String code, name, currency;
  final List<String> labels;
  final bool postal;
}

// Address configuration is independent of the interface language and currency.
const countryProfiles = [
  CountryProfile('', '国家/地区未确认', ['原省级/地区', '原城市/地区', '原区县/补充地区'], ''),
  CountryProfile('CN', '中国大陆', ['省 / 自治区 / 直辖市', '市 / 地区（如适用）', '区 / 县（如适用）'], 'CNY'),
  CountryProfile('JP', '日本 · Japan', ['都道府県', '市区町村', '区 / 其他地区（如适用）'], 'JPY'),
  CountryProfile('KR', '韩国 · 대한민국', ['시 / 도', '시 / 군 / 구', '下级地区（如适用）'], 'KRW'),
  CountryProfile('HK', '中国香港 · Hong Kong', ['地域', '区', '补充地区（选填）'], 'HKD', postal: false),
  CountryProfile('MO', '中国澳门 · Macao', ['地域（选填）', '补充地区（选填）', '其他地区（选填）'], 'MOP', postal: false),
  CountryProfile('SG', '新加坡 · Singapore', [], 'SGD'),
  CountryProfile('US', '美国 · United States', ['State / 州', 'City / Locality', 'County（选填）'], 'USD'),
  CountryProfile('CA', '加拿大 · Canada', ['Province / Territory', 'Municipality / Locality', '补充地区（选填）'], 'CAD'),
  CountryProfile('MX', '墨西哥 · México', ['Estado', 'Municipio / Alcaldía', 'Localidad / Colonia（如适用）'], 'MXN'),
];

CountryProfile countryProfile(String code) => countryProfiles.firstWhere(
  (c) => c.code == code, orElse: () => countryProfiles.first);

const partyTypes = {'unspecified': '类型未确认', 'organization': '公司 / 机构', 'individual': '个人客户'};
const currencyCodes = ['', 'CNY', 'HKD', 'MOP', 'JPY', 'KRW', 'SGD', 'USD', 'CAD', 'MXN', 'EUR', 'GBP'];

String customerRegion(CrmRecord c) => [
  countryLabel(c.text('country_code')),
  c.text('province'), c.text('city'), c.text('district'),
].where((s) => s.isNotEmpty).join(' · ');

String countryLabel(String code) => code.isEmpty ? '国家/地区待确认'
  : countryProfile(code).code.isEmpty ? '未识别的国家/地区：$code'
  : countryProfile(code).name.split(' · ').first;

String customerLocality(CrmRecord c) {
  if(c.text('country_code')=='SG') return '无需省市区';
  final text=['province','city','district'].map((k)=>c.text(k)).where((s)=>s.isNotEmpty).join(' · ');
  return text.isEmpty ? '所在地待补充' : text;
}

String customerRegionStatus(CrmRecord c) {
  if(c.text('country_code').isEmpty) return '国家/地区待确认，原资料已保留';
  if(c.text('country_code')=='SG') return '无需省市区，可补充详细地址';
  if(c.text('region_id').isNotEmpty) return '已选标准地区，下级可手工补充';
  if(['province','city','district'].any((k)=>c.text(k).isNotEmpty)) return '手工所在地，尚未关联标准地区';
  return '已确认国家/地区，所在地待补充';
}

// These are manual supplement fields, not a mandatory global hierarchy.
List<int> manualRegionSlots(String code) => switch(code) {
  'SG' => const [], 'MO' => const [0],
  'HK' || 'US' || 'CA' => const [0,1],
  _ => const [0,1,2],
};

String? customerAddressIssue(Map<String, Object?> values) {
  final code = values['country_code']?.toString() ?? '';
  if(code.isEmpty) return '请选择客户所在国家/地区';
  if (!countryProfiles.any((p) => p.code == code)) return '请选择支持的国家/地区';
  final type = values['party_type']?.toString() ?? 'unspecified';
  if (!partyTypes.containsKey(type)) return '客户类型无效';
  final zip = values['postal_code']?.toString().trim() ?? '';
  if (zip.isEmpty) return null; // CRM archives may have incomplete addresses.
  final pattern = switch (code) {
    'CN' || 'SG' => r'\d{6}', 'JP' => r'\d{3}-?\d{4}',
    'KR' || 'MX' => r'\d{5}', 'US' => r'\d{5}(-\d{4})?',
    'CA' => r'[ABCEGHJ-NPRSTVXY]\d[ABCEGHJ-NPRSTV-Z] ?\d[ABCEGHJ-NPRSTV-Z]\d',
    _ => null,
  };
  if (pattern != null && !RegExp('^(?:$pattern)\$', caseSensitive: false).hasMatch(zip)) {
    return '邮编格式与所选国家/地区不符；也可留空稍后补全';
  }
  return null;
}

void validatePrice(String price, String currency) {
  if (!currencyCodes.contains(currency)) throw const UserFacingError('请选择支持的币种');
  if (price.isNotEmpty && (!RegExp(r'^\d+(\.\d+)?$').hasMatch(price) || currency.isEmpty)) {
    throw const UserFacingError('参考价格需为非负十进制数，并选择币种');
  }
}
