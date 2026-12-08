.PHONY: lint unittests template

lint:
	helm lint ./

unittests:
	helm unittest --strict -f 'unittests/**/*.yaml' ./

template:
	helm template gitlab ./ -n gitlab \
		--set cluster.subdomain=apps.example.com > /dev/null
