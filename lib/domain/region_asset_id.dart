bool isRegionAssetId(String id) =>
    RegExp(r'^[a-f0-9]{64}\.(png|jpg|svg)$').hasMatch(id);
