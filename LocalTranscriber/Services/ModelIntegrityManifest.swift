// MODEL_INTEGRITY_MANIFEST_BEGIN
/// `argmaxinc/whisperkit-coreml` のピン留めリビジョン。
/// LFS ファイルは Hugging Face API の LFS OID（SHA256）、非 LFS ファイルは同リビジョンから取得した実bytesのSHA256。
enum ModelIntegrityManifest {
    static let revision = "0f63a7800b00dd0226abd051b906c246e1907482"
    static let files: [String: [String: String]] = [
        "tiny": [
            "AudioEncoder.mlmodelc/analytics/coremldata.bin":
                "0b25820e5b2ab0b0686b4bea147fb217d1d1bface45170ff4ffde01fa6864ae2",
            "AudioEncoder.mlmodelc/coremldata.bin": "142c33ade402fe41952059f175eb855093dfe09b5d2b84624a31e3a9952ed47d",
            "AudioEncoder.mlmodelc/metadata.json": "5dde769b4120fb9839440f0968d6da48c7d9027a70f1d73f44cb3257b1093791",
            "AudioEncoder.mlmodelc/model.mil": "69048dfa0f9e43591d57e2cad7dbc871159fe884b2d17ae8399921540ecb5809",
            "AudioEncoder.mlmodelc/model.mlmodel": "030d64a3ddd296d6f709691a66a870aab7ee9f19e5fe07e8086245fb85302802",
            "AudioEncoder.mlmodelc/weights/weight.bin":
                "bcd0879f6d1c61832765c7ec05d883d0dcbf1504057b13095fd315484196fc5e",
            "MelSpectrogram.mlmodelc/analytics/coremldata.bin":
                "7f77e6457285248f99cd7aa3fd4cc2efbb17733e63e7023ac53abe1f95785d07",
            "MelSpectrogram.mlmodelc/coremldata.bin":
                "dabdc5aa69f6ef4d97dc9499f5c30514e00e96b53b750b33a5a6471363c71662",
            "MelSpectrogram.mlmodelc/metadata.json": "f2b08d80d9cdd39fc0ccdbb5fac86a5f8dd9bcaa839706c3568be6fe8abd82d4",
            "MelSpectrogram.mlmodelc/model.mil": "b8063d8e57c113472ac7c2d248e44383568a018978a753c1884ac406b997a374",
            "MelSpectrogram.mlmodelc/weights/weight.bin":
                "5b65b76f4e1dab57239e3946f6ab1314a7d1fdfa114485683dd04476ca62adb6",
            "TextDecoder.mlmodelc/analytics/coremldata.bin":
                "bfbe102ae5fb9368974a077f780441dd222fdfb0c7778c1df227ef6a73cbaada",
            "TextDecoder.mlmodelc/coremldata.bin": "292f96416a33f9a80aaa62ead3dd5206aee6c5e6b3ac6cc02c059d38cbf04c6a",
            "TextDecoder.mlmodelc/metadata.json": "01e8288ac875d02cd7155a715727f2732141bc3ea7519bcb43be0f407c7e9c28",
            "TextDecoder.mlmodelc/model.mil": "04224ea00c5d1b3e6a00c33b7b4dafd43434a68ccf3e3fdb42cb221911b945ae",
            "TextDecoder.mlmodelc/model.mlmodel": "1afdfc3a8f3e8d6afc46e1ecc5fb216eadccbf82d9c568e7dbd3955143a1cd0e",
            "TextDecoder.mlmodelc/weights/weight.bin":
                "d0313e1a4ffa88538c141cc3c73e6eb0e3dc54db9d574b21c7c034de688e4951",
            "config.json": "9b59f5e09030bd142035cb2e1456c9edfaf6de11194b79d9d05f27a86571a74c",
            "generation_config.json": "45738853cc16804f73edfa036a56409cc7403ab99424876fc1abe0a9ccf5c6f2",
        ],
        "base": [
            "AudioEncoder.mlmodelc/analytics/coremldata.bin":
                "c4e096b2abd561f00b9b698401df3fbe1a0d0c8d2476ff19cb4e1995680e827e",
            "AudioEncoder.mlmodelc/coremldata.bin": "e316980638e2099e83cb1a93b903717dc12b3c2168d0ab69113764c3767696ba",
            "AudioEncoder.mlmodelc/metadata.json": "d6785fae31c3f86d60058c14c79902f716f106dd9e36af7d3fe78b9c34867fce",
            "AudioEncoder.mlmodelc/model.mil": "dc74813e26fce790fe22a33dcef8be535b9dce566f38a8bdb677f5e07dcf9138",
            "AudioEncoder.mlmodelc/model.mlmodel": "1d42038f84b508da5ce9b953302387ffedc097c346d36a56b765109002b6080e",
            "AudioEncoder.mlmodelc/weights/weight.bin":
                "061ff4d74e5de3937b31288465d6c6f2697f92d121c80b23f51dd26bbdfe642b",
            "MelSpectrogram.mlmodelc/analytics/coremldata.bin":
                "7f77e6457285248f99cd7aa3fd4cc2efbb17733e63e7023ac53abe1f95785d07",
            "MelSpectrogram.mlmodelc/coremldata.bin":
                "dabdc5aa69f6ef4d97dc9499f5c30514e00e96b53b750b33a5a6471363c71662",
            "MelSpectrogram.mlmodelc/metadata.json": "f2b08d80d9cdd39fc0ccdbb5fac86a5f8dd9bcaa839706c3568be6fe8abd82d4",
            "MelSpectrogram.mlmodelc/model.mil": "b8063d8e57c113472ac7c2d248e44383568a018978a753c1884ac406b997a374",
            "MelSpectrogram.mlmodelc/weights/weight.bin":
                "35d74417ef9c765e70f4ef85fe7405015a7086e9af05e3b63a5c2c7c748b2efc",
            "TextDecoder.mlmodelc/analytics/coremldata.bin":
                "6ac1227740ecc2fd7a03df50ac6e2a7f7946acfa77069cf2c486ae0255356b95",
            "TextDecoder.mlmodelc/coremldata.bin": "9f1f6fe409486e2797d3f0c65d9a6d5af596771760548cd86f41939c54cdbe7c",
            "TextDecoder.mlmodelc/metadata.json": "0a64b3686b9a4b2eff0792e7df3cfe1b20467ec5d5ac52c0e01c3dbf6697b65d",
            "TextDecoder.mlmodelc/model.mil": "45b9e61a0f286cddcad96e2c890c7a68460adcaa3319c4907ee4f962dfeb2c8b",
            "TextDecoder.mlmodelc/model.mlmodel": "ae260ff7b95d0c957c3c1f4df4dbeaa0ae6c76bacc55eb86caca8f6820d346f0",
            "TextDecoder.mlmodelc/weights/weight.bin":
                "72325d42a4a4ccc8a6fa974ede6cdf2e0770685a5c4f9da94f41495b94d8d174",
            "config.json": "67e25477d03bf3a1c34bfd137724beed94b5218d0457e8c1d25f70379a61d9d5",
            "generation_config.json": "662a99e3db3067708549d04d5f141910eb455f0935aed0c9b06d707f44bfbcaf",
        ],
        "small": [
            "AudioEncoder.mlmodelc/analytics/coremldata.bin":
                "211457b92a0ced67bb8625efe39799a0030c4fc71eb87d7284ea81043caccde7",
            "AudioEncoder.mlmodelc/coremldata.bin": "d68f152b6573ac55203a3dc8383730e6ecde685c7d2a88815b89820c88e35371",
            "AudioEncoder.mlmodelc/metadata.json": "520e147851258b231299c5a13b0b6d7b973572445706af1ca1dfc6276ff42e77",
            "AudioEncoder.mlmodelc/model.mil": "760173a125b9fadb2f3fac45e1504781c081d619744bffb476eab06ae20a6972",
            "AudioEncoder.mlmodelc/model.mlmodel": "68ca04660b8b050c68ca54c27d97c47e4133bc591422cb7009de8922d56fb8c9",
            "AudioEncoder.mlmodelc/weights/weight.bin":
                "fe35cef2c9406993a635639b16f373f6debb0215ac115b7bf93fa03c8e10310b",
            "MelSpectrogram.mlmodelc/analytics/coremldata.bin":
                "7f77e6457285248f99cd7aa3fd4cc2efbb17733e63e7023ac53abe1f95785d07",
            "MelSpectrogram.mlmodelc/coremldata.bin":
                "dabdc5aa69f6ef4d97dc9499f5c30514e00e96b53b750b33a5a6471363c71662",
            "MelSpectrogram.mlmodelc/metadata.json": "66a60d0babfcae566910a6d699471efde002d92205a7d349e16989ca4d6729d3",
            "MelSpectrogram.mlmodelc/model.mil": "b8063d8e57c113472ac7c2d248e44383568a018978a753c1884ac406b997a374",
            "MelSpectrogram.mlmodelc/weights/weight.bin":
                "267017e533b5f542d195fd9a775f2ba649075128283ce8e86c63a2ec20de5b07",
            "TextDecoder.mlmodelc/analytics/coremldata.bin":
                "39c0d6d55353bc61ef8071081bb958dd1ab7b0b7f2a3338a797f1a64211e084c",
            "TextDecoder.mlmodelc/coremldata.bin": "b2ccd0b8920701386ab9554f7db47b43e55ee07863280ee5d829d5272839adc2",
            "TextDecoder.mlmodelc/metadata.json": "33870a8d1694071f75dfa29314d290e10a2bd693de7268f9419b381056677fc2",
            "TextDecoder.mlmodelc/model.mil": "ebecbd1b3b0350c63541488217811c3f2a75ac72b178b4cfb357f4c300873bd0",
            "TextDecoder.mlmodelc/model.mlmodel": "7ea861c6dfdd866ed0f2e7fe0c3df7459daa44481cb25236e03698dd6d259391",
            "TextDecoder.mlmodelc/weights/weight.bin":
                "bfea8044a8f38e8d33f56585b1e75ce023d3845e2a945e20480bd7e16558016e",
            "config.json": "12f8d45c3e5da28148d88d257684e77296e4d922009e1bc5289b05b756859422",
            "generation_config.json": "169e76633bb28ac383cdfaad2527e662d0d532a15f8437ce94c02c10bc713b71",
        ],
        "large-v3-v20240930_626MB": [
            "AudioEncoder.mlmodelc/analytics/coremldata.bin":
                "56793886ab1adb9ca8a4e335efbe8af6640f40d958ab2d29c3ad2d7d6f712e95",
            "AudioEncoder.mlmodelc/coremldata.bin": "ffa9eb76e8e9d9be75a4d527e5249e61d67fd43081c5aa110fd24efa6c8c5ea3",
            "AudioEncoder.mlmodelc/metadata.json": "a87a3375afe79e88e27af30247e234e706b98679dedfd1b021a74f7ee108c669",
            "AudioEncoder.mlmodelc/model.mil": "3cec2580fb07b12a88087f0e1586c6ba2982980eb36499561e1ffca2b0950442",
            "AudioEncoder.mlmodelc/weights/weight.bin":
                "e4740fa28ed65907af754af893dfce98473fafb84dd8d718ad346985fe7678c1",
            "MelSpectrogram.mlmodelc/analytics/coremldata.bin":
                "c5be419f8622083ac7046306400643539f0e7577c843448c36defc090d41e7ce",
            "MelSpectrogram.mlmodelc/coremldata.bin":
                "2bfc12cffc2e45e039c7a18f384f09adffb72c182fcd93f9413d405d1a6c1130",
            "MelSpectrogram.mlmodelc/metadata.json": "2bc552e09a6f124d9e6c178dd1a6979e010206acb26308b2224887c9dcbeb35f",
            "MelSpectrogram.mlmodelc/model.mil": "c270b95b5f81d7f7d0b8a3e8f991d4e5812a37cad29349868a35b91f3a6a4463",
            "MelSpectrogram.mlmodelc/weights/weight.bin":
                "009d9fb8f6b589accfa08cebf1c712ef07c3405229ce3cfb3a57ee033c9d8a49",
            "TextDecoder.mlmodelc/analytics/coremldata.bin":
                "3913b8c9716b284a917cf3744f4d415f2a05e2b910594a14c6cc10092284d3f8",
            "TextDecoder.mlmodelc/coremldata.bin": "3faabaf66930e66956d8291d0ff485fb382496e30a91a7185548b9b898ce90a9",
            "TextDecoder.mlmodelc/metadata.json": "994f6030d7b1a8be999940444c3cf5d6a57d40ddd4423cf1d1fc93520aa1b052",
            "TextDecoder.mlmodelc/model.mil": "dbe833be9e64348c95b7fa598d0ae4309a91aedce4e82fa500a714b0e4b5d754",
            "TextDecoder.mlmodelc/weights/weight.bin":
                "d69700903d518ada33170ab77faaaf464496fb9ff65752c6d5a6109aa2fb02db",
            "config.json": "f01d83dd891791d6f12421c05d3ed8ebbe70866f10d6c9a7a7e80b558ce5a0f1",
            "generation_config.json": "7fbb053a023be11fbeccd8421811610308143daa93d9617c52aab4a0fa1491c6",
        ],
        "large-v3-v20240930_turbo": [
            "AudioEncoder.mlmodelc/analytics/coremldata.bin":
                "b58d36a7f4a729570b46b424ed8d847baefa07580e6cb9d47773ae738f8b845a",
            "AudioEncoder.mlmodelc/coremldata.bin": "ffa9eb76e8e9d9be75a4d527e5249e61d67fd43081c5aa110fd24efa6c8c5ea3",
            "AudioEncoder.mlmodelc/metadata.json": "3f8920fecd553c40dfc978e1b2664cefbac80d97937c2c160e079b37cfa95e13",
            "AudioEncoder.mlmodelc/model.mil": "9aac7799f12bc5fc414cb0bd6b60536d4fb7723d8bb0d879e3c0ceb220b224aa",
            "AudioEncoder.mlmodelc/model.mlmodel": "c5eb570c19871d7b0c59e0a84718cc9c8cde77a94273886de87e866961262e2c",
            "AudioEncoder.mlmodelc/weights/weight.bin":
                "98daf651a919978e28fe185daf55ce2f70085a8e59fa07fe8a4d08c87d368ae4",
            "MelSpectrogram.mlmodelc/analytics/coremldata.bin":
                "c5be419f8622083ac7046306400643539f0e7577c843448c36defc090d41e7ce",
            "MelSpectrogram.mlmodelc/coremldata.bin":
                "98efa1e351b759e078c4044668926d32bee886caf7596ae897e08e21da45565a",
            "MelSpectrogram.mlmodelc/metadata.json": "2bc552e09a6f124d9e6c178dd1a6979e010206acb26308b2224887c9dcbeb35f",
            "MelSpectrogram.mlmodelc/model.mil": "c270b95b5f81d7f7d0b8a3e8f991d4e5812a37cad29349868a35b91f3a6a4463",
            "MelSpectrogram.mlmodelc/weights/weight.bin":
                "009d9fb8f6b589accfa08cebf1c712ef07c3405229ce3cfb3a57ee033c9d8a49",
            "TextDecoder.mlmodelc/analytics/coremldata.bin":
                "47703aed03fbfa5128e118cfe6519024006f953a53e921d66003f1412c27996c",
            "TextDecoder.mlmodelc/coremldata.bin": "605dad4099a82cf2c7afe93e6d8e322f1c16d4160ab27bd017ec2517b81c1bdd",
            "TextDecoder.mlmodelc/metadata.json": "de6afb1e8fa1d01568b8d96283ca17af19f6124f151d0fdbdbd5917edc7b4836",
            "TextDecoder.mlmodelc/model.mil": "1a1c2ec962fc7c9d2de9e2e4cf2d3827c8671f86a918b5698c00bf62c322ed3f",
            "TextDecoder.mlmodelc/model.mlmodel": "03b79e4355e814c56239ea809e5d8f6432d70d74256bc9d70c27184fe9fcec48",
            "TextDecoder.mlmodelc/weights/weight.bin":
                "47b2703aa37448e09cf2f06e45984fabd5ded4c34ba3400cec38a5294af39dc1",
            "TextDecoderContextPrefill.mlmodelc/analytics/coremldata.bin":
                "97639d36c7b137ea51c3c39b175911788f4d4a601ab03cd67a4b14164c3145e1",
            "TextDecoderContextPrefill.mlmodelc/coremldata.bin":
                "2c159f5c862ec187092ea58e755d8c0b298952e22f3d75da023d7693c1c7389e",
            "TextDecoderContextPrefill.mlmodelc/metadata.json":
                "eb88dc350fa6748a8bc3fa5fb10958152c138752ebbbac1824d2f99b4c9fc068",
            "TextDecoderContextPrefill.mlmodelc/model.mil":
                "990ff5052fd817e28ba7c34d9d06d324c69c7c0630b6eaac9cfdf08329dbcb34",
            "TextDecoderContextPrefill.mlmodelc/weights/weight.bin":
                "1310070082639173e9d81508c5f220692d489e85655aa6883cc1c7506da7fcfd",
            "config.json": "f01d83dd891791d6f12421c05d3ed8ebbe70866f10d6c9a7a7e80b558ce5a0f1",
            "generation_config.json": "7fbb053a023be11fbeccd8421811610308143daa93d9617c52aab4a0fa1491c6",
        ],
        "large-v3-v20240930_turbo_632MB": [
            "AudioEncoder.mlmodelc/analytics/coremldata.bin":
                "0dd9f529c744ed3c6be67f699588f7aadc4f366b5b7301dc31bd3f199944fbcc",
            "AudioEncoder.mlmodelc/coremldata.bin": "ffa9eb76e8e9d9be75a4d527e5249e61d67fd43081c5aa110fd24efa6c8c5ea3",
            "AudioEncoder.mlmodelc/metadata.json": "2cd0538f90a012de3f07d38669026d527490eff1dcfd2479a81c48206a90f0a2",
            "AudioEncoder.mlmodelc/model.mil": "ef5a252831e61bb91d6547fe1add3d0658895b518d47d70004322b40a2192668",
            "AudioEncoder.mlmodelc/weights/weight.bin":
                "e4740fa28ed65907af754af893dfce98473fafb84dd8d718ad346985fe7678c1",
            "MelSpectrogram.mlmodelc/analytics/coremldata.bin":
                "c5be419f8622083ac7046306400643539f0e7577c843448c36defc090d41e7ce",
            "MelSpectrogram.mlmodelc/coremldata.bin":
                "98efa1e351b759e078c4044668926d32bee886caf7596ae897e08e21da45565a",
            "MelSpectrogram.mlmodelc/metadata.json": "2bc552e09a6f124d9e6c178dd1a6979e010206acb26308b2224887c9dcbeb35f",
            "MelSpectrogram.mlmodelc/model.mil": "c270b95b5f81d7f7d0b8a3e8f991d4e5812a37cad29349868a35b91f3a6a4463",
            "MelSpectrogram.mlmodelc/weights/weight.bin":
                "009d9fb8f6b589accfa08cebf1c712ef07c3405229ce3cfb3a57ee033c9d8a49",
            "TextDecoder.mlmodelc/analytics/coremldata.bin":
                "4b5119bdc621c3c494f63846dc3ed43852e88826fc3b6345d42272d4b7e67724",
            "TextDecoder.mlmodelc/coremldata.bin": "605dad4099a82cf2c7afe93e6d8e322f1c16d4160ab27bd017ec2517b81c1bdd",
            "TextDecoder.mlmodelc/metadata.json": "e3ce6d83884552ffcc2c34799e8e1211dcda59f1aaea5a79bf988c6cd16abbf0",
            "TextDecoder.mlmodelc/model.mil": "ebaf8566f367b6465276c3ed57bb99063888fa955b67828585bf19db24c85f56",
            "TextDecoder.mlmodelc/weights/weight.bin":
                "d69700903d518ada33170ab77faaaf464496fb9ff65752c6d5a6109aa2fb02db",
            "TextDecoderContextPrefill.mlmodelc/analytics/coremldata.bin":
                "97639d36c7b137ea51c3c39b175911788f4d4a601ab03cd67a4b14164c3145e1",
            "TextDecoderContextPrefill.mlmodelc/coremldata.bin":
                "2c159f5c862ec187092ea58e755d8c0b298952e22f3d75da023d7693c1c7389e",
            "TextDecoderContextPrefill.mlmodelc/metadata.json":
                "eb88dc350fa6748a8bc3fa5fb10958152c138752ebbbac1824d2f99b4c9fc068",
            "TextDecoderContextPrefill.mlmodelc/model.mil":
                "990ff5052fd817e28ba7c34d9d06d324c69c7c0630b6eaac9cfdf08329dbcb34",
            "TextDecoderContextPrefill.mlmodelc/weights/weight.bin":
                "1310070082639173e9d81508c5f220692d489e85655aa6883cc1c7506da7fcfd",
            "config.json": "f01d83dd891791d6f12421c05d3ed8ebbe70866f10d6c9a7a7e80b558ce5a0f1",
            "generation_config.json": "7fbb053a023be11fbeccd8421811610308143daa93d9617c52aab4a0fa1491c6",
        ],
    ]
}
// MODEL_INTEGRITY_MANIFEST_END
