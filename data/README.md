# Historical input data

Place the historical YouTube trending files in this directory before running `scripts/aws_copy.sh`. The script expects one CSV and one category JSON file for each region: `CA`, `DE`, `FR`, `GB`, `IN`, `JP`, `KR`, `MX`, `RU`, and `US`.

For example, the Canadian files must be named `CAvideos.csv` and `CA_category_id.json`. Raw CSV and JSON files are ignored by Git; obtain the dataset separately and review its license and redistribution terms. Check file encoding before processing, because some historical files may contain invalid UTF-8 sequences.
